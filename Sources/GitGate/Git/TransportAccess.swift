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

    /* This history drives the sidebar only. Git always checks the server. */
    private var publicReadsURL: URL { directory.appending(path: "public-reads.json") }

    var publicReads: [String] {
        (try? JSONDecoder().decode([String].self, from: Data(contentsOf: publicReadsURL))) ?? []
    }

    func recordPublicRead(_ target: Destination, allowed: Bool) throws {
        try locked {
            var paths = publicReads
            if allowed ? paths.first == target.path : !paths.contains(target.path) { return }
            paths.removeAll { $0 == target.path }
            if allowed { paths.insert(target.path, at: 0) }
            try JSONEncoder().encode(Array(paths.prefix(250))).write(to: publicReadsURL, options: .atomic)
        }
    }
}
