import AuthenticationServices

@MainActor final class OAuthLogin: NSObject, ASWebAuthenticationPresentationContextProviding {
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
        let request = try client.request(host: host, fields: challenge.exchange(callback))
        let (data, response) = try await network.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let reply = try? JSONDecoder().decode(OAuthSession.Response.self, from: data) else {
            throw GateError("Connexion refusée. Vérifiez le Client ID et les réglages OAuth de \(host).")
        }
        return try OAuthSession(reply)
    }
}
