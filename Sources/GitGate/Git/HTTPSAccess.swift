import Foundation

/* The peer, operation and path are constructed here, never supplied as a URL
   by the caller. The only write endpoint receives the exact reviewed bytes. */
@MainActor struct HTTPSAccess {
    let workspace: Workspace
    let item: Credential?
    let target: Destination
    let push: Bool
    private var service: String { push ? "git-receive-pack" : "git-upload-pack" }

    struct AuthenticationRequired: LocalizedError {
        var errorDescription: String? { "Accès refusé ou dépôt introuvable. Vérifiez le compte et l’adresse du dépôt." }
    }

    func discover() throws -> Data {
        var refs = try send(nil)
        guard try GitPackets.next(&refs) == Data("# service=\(service)\n".utf8),
              try GitPackets.next(&refs) == nil else { throw GitPackets.invalid }
        return refs
    }

    func post(_ body: Data) throws -> Data {
        let config = try workspace.load()
        if push {
            try Self.review(body, target: target, config: config, trusted: Keychain.Policy.current(),
                            git: workspace.git, approve: PushGuard.prompt)
        }
        return try send(body, reviewed: config)
    }

    static func review(_ body: Data, target: Destination, config: Configuration, trusted: Keychain.Policy?,
                       git: Git, approve: (String, PushRule.Mode, [PushUpdate], Git) throws -> Void) throws {
        guard let trusted, trusted == Keychain.Policy(config) else {
            throw GateError("Règles de push non vérifiées. Reconnectez GitGate.")
        }
        let updates = try GitPackets.updates(body)
        guard trusted.active else { return }
        func canonical(_ path: String) -> String {
            path.lowercased().replacingOccurrences(of: #"^([^/]+):443/"#, with: "$1/", options: .regularExpression)
        }
        let modes = trusted.rules.compactMap { path, rule in
            canonical(path) == canonical(target.path) ? rule.approval(for: updates) : nil
        }
        if modes.contains(.touch) { try approve(target.path, .touch, updates, git) }
        else if modes.contains(.ask) { try approve(target.path, .ask, updates, git) }
    }

    private func send(_ body: Data?, reviewed: Configuration? = nil) throws -> Data {
        let config = try workspace.load()
        let current = config.credential(for: target)
        let permitted = if let item { item == current && !item.expired }
                        else { !push && (current != nil || config.clients[target.scope.host] != nil) }
        guard reviewed == nil || reviewed == config, config.includes(.https), permitted,
              try workspace.git.isConnected(to: workspace.includeURL),
              let url = URL(string: "https://\(target.path).git/" + (body == nil ? "info/refs?service=\(service)" : service))
        else { throw GateError("Accès HTTPS indisponible.") }

        if push && body != nil {
            guard try Keychain.Policy.current() == Keychain.Policy(config) else {
                throw GateError("Règles modifiées. Relancez le push.")
            }
        }
        var request = URLRequest(url: url)
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/x-\(service)-request", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        if let item {
            let username = item.oauth?.provider == .gitlab ? "oauth2" : item.oauth?.provider == .github ? "x-access-token" : item.account
            var credentials = Data((username + ":").utf8)
            credentials.append(try workspace.accessToken(item))
            request.setValue("Basic " + credentials.base64EncodedString(), forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try HTTP.send(request)
        if [401, 403, 404].contains(response.statusCode) {
            if body == nil { throw AuthenticationRequired() }
            if item == nil { try? workspace.recordPublicRead(target, allowed: false) }
        }
        if response.statusCode == 401, let item {
            try? workspace.record(.rejected, for: item, repo: target.repo)
            throw GateError(push ? "Jeton refusé. Remplacez-le dans GitGate." : "Accès refusé en cours de lecture. Relancez la commande Git.")
        }
        let type = body == nil ? "advertisement" : "result"
        guard response.statusCode == 200, response.mimeType == "application/x-\(service)-\(type)" else {
            throw GateError("Réponse Git inattendue (HTTP \(response.statusCode)).")
        }
        if let item { try? workspace.record(.accepted, for: item, repo: target.repo) }
        return data
    }
}
