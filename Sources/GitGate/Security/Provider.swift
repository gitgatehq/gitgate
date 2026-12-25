import Foundation

/* Check a token only after the user submits it. Requests stay on the selected
   host, except for GitHub's documented API domain. Never follow redirects. */
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/* Git works without an API. Only a selected integration can perform an account lookup. */
enum Provider: String, Codable, Sendable {
    case git = "Manual"
    case gitlab = "GitLab"
    case forgejo = "Forgejo / Gitea"
    case github = "GitHub"

    static func suggested(for host: String) -> Provider {
        switch host {
        case "gitlab.com": .gitlab
        case "github.com": .github
        default: .git
        }
    }

    static func choices(for host: String) -> [Provider] {
        let preset = suggested(for: host)
        return preset == .git ? [.git, .gitlab, .forgejo] : [.git, preset]
    }

    func createURL(for scope: Scope) -> URL? {
        switch self {
        case .git: return nil
        case .gitlab: return URL(string: "https://\(scope.host)/-/user_settings/personal_access_tokens")
        case .forgejo: return URL(string: "https://\(scope.host)/user/settings/applications")
        case .github:
            guard scope.host == "github.com" else { return nil }
            return URL(string: "https://github.com/settings/personal-access-tokens/new")?.appending(queryItems: [
                .init(name: "name", value: "GitGate · " + scope.owner),
                .init(name: "target_name", value: scope.owner),
                .init(name: "contents", value: "read")
            ])
        }
    }

    func request(_ token: String, host: String) throws -> URLRequest? {
        try Keychain.validate(token)
        guard try Scope.server(host) == host else { throw GateError("Serveur invalide.") }
        let endpoint: String
        switch self {
        case .git: return nil
        case .forgejo: endpoint = "https://\(host)/api/v1/user"
        case .gitlab: endpoint = "https://\(host)/api/v4/user"
        case .github:
            guard host == "github.com" else { throw GateError("Saisissez l’identifiant pour ce serveur.") }
            endpoint = "https://api.github.com/user"
        }
        guard let url = URL(string: endpoint) else { throw GateError("Serveur invalide.") }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.setValue((self == .forgejo ? "token " : "Bearer ") + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("GitGate", forHTTPHeaderField: "User-Agent")
        return request
    }

    func prepare(_ item: Credential, token: String) async throws -> Credential {
        guard var request = try request(token, host: item.scope.host) else {
            guard Scope.validAccount(item.account) else { throw GateError("Indiquez votre identifiant Git.") }
            return item
        }
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: request, delegate: NoRedirect())
        guard let http = response as? HTTPURLResponse else { throw GateError("Réponse inattendue du serveur.") }
        var verified = try account(item, data: data, response: http)
        if self == .gitlab {
            // Some GitLab tokens allow Git or account reads without access to token metadata.
            request.url = URL(string: "https://\(item.scope.host)/api/v4/personal_access_tokens/self")
            request.timeoutInterval = 5
            if let (body, info) = try? await session.data(for: request, delegate: NoRedirect()),
               (info as? HTTPURLResponse)?.statusCode == 200 {
                try Self.applyGitLabMetadata(body, to: &verified)
            }
        }
        return verified
    }

    func account(_ item: Credential, data: Data, response: HTTPURLResponse) throws -> Credential {
        struct Account: Decodable { let login: String?; let username: String? }
        guard response.statusCode == 200, let user = try? JSONDecoder().decode(Account.self, from: data),
              let name = self == .gitlab ? user.username : user.login, Scope.validAccount(name) else {
            throw GateError("Compte introuvable (HTTP \(response.statusCode)). Vérifiez le jeton ou saisissez l’identifiant dans Options du serveur.")
        }
        var result = item
        result.account = name
        if self == .github {
            if let raw = response.value(forHTTPHeaderField: "GitHub-Authentication-Token-Expiration") {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
                result.expiry = formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
            }
        }
        guard !result.expired else { throw GateError("Ce jeton a expiré.") }
        return result
    }

    static func applyGitLabMetadata(_ data: Data, to item: inout Credential) throws {
        struct Metadata: Decodable {
            let expires_at: String?
            let active: Bool?
        }
        guard let info = try? JSONDecoder().decode(Metadata.self, from: data) else { return }
        if let day = info.expires_at {
            item.expiry = ISO8601DateFormatter().date(from: day + "T00:00:00Z")
        }
        guard info.active != false, !item.expired else { throw GateError("Ce jeton est inactif.") }
    }
}

extension Store {
    func provider(for host: String) -> Provider {
        let known = Provider.suggested(for: host)
        if known != .git { return known }
        let providers = Set(config.credentials.filter { $0.scope.host == host }.map(\.provider))
        return providers.count == 1 ? providers.first ?? .git : .git
    }
}
