import AuthenticationServices
import Observation

/* GitHub's device grant needs no embedded secret. GitLab and Forgejo
   use a browser session bound to a single PKCE challenge. */
@MainActor @Observable final class OAuthLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
    private(set) var code: String?
    private var browser: ASWebAuthenticationSession?
    private let anchor: NSWindow
    private let client: OAuthClient
    private let host: String
    private let network: URLSession

    init(client: OAuthClient, host: String, anchor: NSWindow) {
        self.client = client
        self.host = host
        self.anchor = anchor
        network = HTTP.session()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { anchor }

    func cancel() {
        browser?.cancel()
        network.invalidateAndCancel()
    }

    func login() async throws -> OAuthSession {
        defer { network.invalidateAndCancel() }
        if client.provider == .github { return try await github() }
        let challenge = OAuthChallenge()
        let url = try challenge.url(client: client, host: host)
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "eu.quandelia.gitgate") { url, _ in
                if let url { continuation.resume(returning: url) }
                else { continuation.resume(throwing: CancellationError()) }
            }
            browser = session
            session.presentationContextProvider = self
            if !session.start() { continuation.resume(throwing: GateError("Impossible d’ouvrir le navigateur.")) }
        }
        try Task.checkCancellation()
        let reply: OAuthSession.Response = try await post(challenge.exchange(callback))
        return try OAuthSession(reply)
    }

    private func post<T: Decodable>(_ fields: [String: String], device: Bool = false) async throws -> T {
        let request = try client.request(host: host, fields: fields, device: device)
        let (data, response) = try await network.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let value = try? JSONDecoder().decode(T.self, from: data) else {
            throw GateError("Connexion refusée. Vérifiez le Client ID et les réglages OAuth de \(host).")
        }
        return value
    }

    private func github() async throws -> OAuthSession {
        struct Device: Decodable {
            let device_code: String
            let user_code: String
            let expires_in: Int
            let interval: Int
        }
        let device: Device = try await post([:], device: true)
        guard (1...1800).contains(device.expires_in), (1...120).contains(device.interval) else {
            throw GateError("Délai de connexion GitHub invalide.")
        }
        try Task.checkCancellation()
        code = device.user_code
        NSWorkspace.shared.open(URL(string: "https://github.com/login/device")!)
        let limit = ContinuousClock.now.advanced(by: .seconds(device.expires_in))
        var delay = device.interval
        while ContinuousClock.now < limit {
            try await Task.sleep(for: .seconds(delay))
            let response: OAuthSession.Response = try await post([
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code", "device_code": device.device_code
            ])
            switch response.error {
            case "authorization_pending": continue
            case "slow_down": delay += 5
            case "access_denied": throw GateError("Accès refusé sur GitHub.")
            case "expired_token": throw GateError("Le code GitHub a expiré. Réessayez.")
            default: return try OAuthSession(response)
            }
        }
        throw GateError("Le code GitHub a expiré. Réessayez.")
    }
}
