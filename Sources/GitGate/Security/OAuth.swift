import CryptoKit
import Foundation

/* Only the public registration is saved in workspace.json. The server is
   always the Git destination, never a URL supplied by an OAuth response. */
struct OAuthClient: Codable, Equatable, Sendable {
    let provider: Provider
    let id: String
    static let callback = "eu.quandelia.gitgate://oauth/callback"
    var name: String { provider == .forgejo ? "Forgejo" : provider.rawValue }

    func validate(host: String) throws {
        guard try Scope.server(host) == host, provider != .git,
              Provider.choices(for: host).contains(provider),
              id.wholeMatch(of: /[A-Za-z0-9._-]{1,256}/) != nil else {
            throw GateError("Vérifiez le serveur, le fournisseur et le Client ID public.")
        }
    }

    // Public desktop identifiers. No application secret is needed for either flow.
    static let bundled = [
        "github.com": OAuthClient(provider: .github, id: "Iv23liRHZBoIOdPXFRpS"),
        "gitlab.com": OAuthClient(provider: .gitlab, id: "d63d5a2a2a0faa87a0c523285398a077b561ac4c2562c79f34df8bbbce49c5eb")
    ]

    func request(host: String, fields: [String: String], device: Bool = false) throws -> URLRequest {
        try validate(host: host)
        let path = device ? "/login/device/code" : provider == .gitlab ? "/oauth/token" : "/login/oauth/access_token"
        guard let url = URL(string: "https://\(host)\(path)") else { throw GateError("Serveur invalide.") }
        var values = fields
        values["client_id"] = id
        if provider != .github { values["redirect_uri"] = Self.callback }
        var form = URLComponents()
        form.queryItems = values.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("GitGate", forHTTPHeaderField: "User-Agent")
        return request
    }
}

extension Configuration {
    var clients: [String: OAuthClient] {
        OAuthClient.bundled.merging(oauthClients ?? [:]) { builtIn, _ in builtIn }
    }
}

/* Authorization code + PKCE for public desktop clients. */
struct OAuthChallenge {
    let state = UUID().uuidString
    let verifier = UUID().uuidString + UUID().uuidString

    func url(client: OAuthClient, host: String) throws -> URL {
        try client.validate(host: host)
        let challenge = Data(SHA256.hash(data: Data(verifier.utf8))).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let path = client.provider == .gitlab ? "/oauth/authorize" : "/login/oauth/authorize"
        var parts = URLComponents(string: "https://\(host)\(path)")
        var fields = ["response_type": "code", "client_id": client.id, "state": state,
                      "redirect_uri": OAuthClient.callback, "code_challenge": challenge, "code_challenge_method": "S256"]
        if client.provider == .gitlab { fields["scope"] = "read_user write_repository" }
        parts?.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = parts?.url else { throw GateError("Adresse de connexion invalide.") }
        return url
    }

    func exchange(_ url: URL) throws -> [String: String] {
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let params = parts?.queryItems ?? []
        parts?.query = nil
        guard parts?.string == OAuthClient.callback,
              params.filter({ $0.name == "state" }).map(\.value) == [state],
              !params.contains(where: { $0.name == "error" }),
              params.filter({ $0.name == "code" }).count == 1,
              let code = params.first(where: { $0.name == "code" })?.value, !code.isEmpty else {
            throw GateError("Retour de connexion invalide ou accès refusé.")
        }
        return ["grant_type": "authorization_code", "code": code, "code_verifier": verifier]
    }
}

/* A single Keychain value keeps rotated access and refresh tokens together. */
struct OAuthSession: Codable {
    let access: String
    let refresh: String?
    let expires: Date?

    struct Response: Decodable {
        let access_token: String?
        let refresh_token: String?
        let expires_in: Int?
        let error: String?
    }

    init(_ response: Response, previous: String? = nil) throws {
        guard response.error == nil, let value = response.access_token else {
            throw GateError("Connexion refusée ou expirée. Reconnectez le compte.")
        }
        access = value
        refresh = response.refresh_token ?? previous
        expires = response.expires_in.map { Date().addingTimeInterval(Double($0)) }
        try validate()
    }

    func validate() throws {
        try Keychain.validate(access)
        if let refresh { try Keychain.validate(refresh) }
    }

    func encoded() throws -> String { String(decoding: try JSONEncoder().encode(self), as: UTF8.self) }
}

extension Workspace {
    // Git launches a process per remote. Serialize rotation across concurrent fetches.
    func accessToken(_ item: Credential, exchange: (URLRequest) throws -> (Data, HTTPURLResponse) = HTTP.send) throws -> Data {
        guard let client = item.oauth else { return try Keychain.read(item) }
        var token = Data()
        try locked {
            var session = try JSONDecoder().decode(OAuthSession.self, from: Keychain.read(item))
            if let expires = session.expires, expires.timeIntervalSinceNow < 60 {
                guard let refresh = session.refresh else { throw OAuthExpired() }
                let request = try client.request(host: item.scope.host, fields: [
                    "grant_type": "refresh_token", "refresh_token": refresh
                ])
                let (data, http) = try exchange(request)
                if [400, 401].contains(http.statusCode) { throw OAuthExpired() }
                guard http.statusCode == 200 else { throw GateError("Renouvellement indisponible. Réessayez plus tard.") }
                let reply = try JSONDecoder().decode(OAuthSession.Response.self, from: data)
                if reply.error != nil { throw OAuthExpired() }
                session = try OAuthSession(reply, previous: refresh)
                try Keychain.rotate(session, for: item)
            }
            token = Data(session.access.utf8)
        }
        return token
    }

    struct OAuthExpired: Error {}
}
