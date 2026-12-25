import Foundation

struct AccessRequest: Sendable {
    let target: Destination
    let username: String?
    let path: String

    init(target: Destination, username: String? = nil, path: String? = nil) {
        self.target = target
        self.username = username
        self.path = path ?? [target.scope.owner, target.repo].filter { !$0.isEmpty }.joined(separator: "/") + ".git"
    }

    init(remote: String) throws {
        guard remote.hasPrefix("gitgate://"), let url = URLComponents(string: remote),
              let target = Destination(remote: remote), !target.repo.lowercased().hasSuffix(".git"),
              url.user.map(Scope.validAccount) ?? true else { throw GitPackets.invalid }
        self.init(target: target, username: url.user, path: String(url.path.dropFirst()))
    }

    func accepts(_ account: String) -> Bool { username == nil || username == account }

    func reusable(in config: Configuration) -> [Credential] {
        config.credentials.filter {
            $0.scope == target.scope && !$0.expired && accepts($0.account) && !$0.repositories.isEmpty
        }
    }
}

struct Activity: Codable, Equatable {
    var repositories: [String] = []
    var rejected: Set<String> = []
}

extension Workspace {
    func activity(_ id: UUID) -> Activity {
        (try? JSONDecoder().decode(Activity.self, from: Data(contentsOf: usage(id)))) ?? Activity()
    }

    enum Outcome { case accepted, rejected }

    func record(_ outcome: Outcome, for item: Credential, repo: String) throws {
        try locked {
            var entry = activity(item.id)
            switch outcome {
            case .accepted:
                entry.rejected.remove(repo)
                entry.repositories.removeAll { $0 == repo }
                entry.repositories.insert(repo, at: 0)
                if entry.repositories.count > 250 {
                    entry.rejected.remove(entry.repositories.removeLast())
                }
            case .rejected:
                entry.rejected.insert(repo)
            }
            try JSONEncoder().encode(entry).write(to: usage(item.id), options: .atomic)
        }
    }
}

/* A rejected token can still work for other repositories. Remember the rejection
   only for this path and let the next interactive request offer a replacement. */
@MainActor enum TransportAccess {
    static func resolve(request: AccessRequest, workspace: Workspace, interactive: Bool,
                       prompt: @MainActor (Workspace, AccessRequest, Credential?) throws -> Void = AccessWindow.show) throws -> Credential {
        let target = request.target
        let config = try workspace.load()
        guard config.includes(.https), try workspace.git.isConnected(to: workspace.includeURL) else {
            throw GateError("GitGate est déconnecté.")
        }
        let item = config.credential(for: target)
        if let item, !request.accepts(item.account) { throw GateError("L’identifiant Git diffère du compte enregistré.") }
        if let item, !item.expired, !workspace.activity(item.id).rejected.contains(target.repo) {
            do {
                try Keychain.requireItem(item)
                return item
            } catch is Keychain.MissingItem { /* Offer a replacement. */ }
        }
        guard interactive else { throw GateError("Ouvrez GitGate pour configurer ce dépôt.") }
        try prompt(workspace, request, item)
        let updated = try workspace.load()
        guard updated.includes(.https), try workspace.git.isConnected(to: workspace.includeURL),
              let saved = updated.credential(for: target) else { throw GateError("GitGate déconnecté.") }
        guard !saved.expired, request.accepts(saved.account) else { throw GateError("Accès refusé.") }
        return saved
    }
}
