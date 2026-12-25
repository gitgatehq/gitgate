import Foundation
import Security

/* GCM's default macOS store uses a generic password per Git service and account.
   Discover only metadata for the exact HTTPS request, never the entire Keychain. */
struct KeychainImport: Hashable {
    let account: String
    private let service: String?
    private let reference: Data
    let target: Destination
    struct Group: Hashable {
        let scope: Scope
        let reference: Data
    }
    var group: Group { Group(scope: target.scope, reference: reference) }

    static func matches(for request: AccessRequest, in config: Configuration) -> [Self] {
        let target = request.target
        let host = target.scope.host
        guard config.credential(for: target) == nil,
              !host.hasPrefix("oauth-refresh-token."),
              let path = request.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return [] }

        let server = "git:https://\(host)"
        // GCM also uses a reserved path for OAuth refresh data.
        if path != "refresh_token" {
            let exact = matches(service: server + "/" + path, request: request) + internet(request, exact: true)
            if !exact.isEmpty { return exact }
        }
        // Prefer GitGate's existing reuse prompt over copying the same host token again.
        guard request.reusable(in: config).isEmpty else { return [] }
        return matches(service: server, request: request) + internet(request, exact: false)
    }

    /* git-credential-osxkeychain stores HTTPS internet passwords. Accept
       only the exact host, port and path, or a root-scoped fallback. */
    private static func internet(_ request: AccessRequest, exact: Bool) -> [Self] {
        let host = request.target.scope.host.split(separator: ":")
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: String(host[0]),
            kSecAttrProtocol as String: kSecAttrProtocolHTTPS,
            kSecAttrAuthenticationType as String: kSecAttrAuthenticationTypeDefault,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecReturnPersistentRef as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let rows = result as? [[String: Any]] else { return [] }
        return rows.compactMap { row -> Self? in
            guard let account = row[kSecAttrAccount as String] as? String, Scope.validAccount(account),
                  request.accepts(account), account.lowercased() != "oauth2",
                  let reference = row[kSecValuePersistentRef as String] as? Data else { return nil }
            let candidate = Self(account: account, service: nil, reference: reference, target: request.target)
            guard candidate.acceptsInternet(row) else { return nil }
            let path = row[kSecAttrPath as String] as? String ?? ""
            let matches = exact ? [request.path, "/" + request.path].contains(path) : ["", "/"].contains(path)
            return matches ? candidate : nil
        }.sorted { $0.account < $1.account }
    }

    private func acceptsInternet(_ row: [String: Any]) -> Bool {
        let host = target.scope.host.split(separator: ":")
        let port = row[kSecAttrPort as String] as? Int ?? 0
        let path = row[kSecAttrPath as String] as? String ?? ""
        let full = [target.scope.owner, target.repo].filter { !$0.isEmpty }.joined(separator: "/")
        return row[kSecAttrServer as String] as? String == String(host[0])
            && row[kSecAttrProtocol as String] as? String == (kSecAttrProtocolHTTPS as String)
            && (host.count == 2 ? Int(host[1]) == port : port == 0 || port == 443)
            && ["", "/", full, "/" + full, full + ".git", "/" + full + ".git"].contains(path)
    }

    private static func matches(service: String, request: AccessRequest) -> [Self] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
            kSecReturnPersistentRef as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let rows = result as? [[String: Any]] else { return [] }
        return rows.compactMap { row -> Self? in
            guard row[kSecAttrService as String] as? String == service,
                  let account = row[kSecAttrAccount as String] as? String,
                  Scope.validAccount(account), request.accepts(account), account.lowercased() != "oauth2",
                  let reference = row[kSecValuePersistentRef as String] as? Data else { return nil }
            return Self(account: account, service: service, reference: reference, target: request.target)
        }.sorted { $0.account < $1.account }
    }

    /* Only the explicit Import action can read the selected item. Check the original
       reference, service and account again in case Keychain changed under the prompt. */
    @MainActor func save(to store: Store, allRepositories: Bool = false, selected: [Self] = []) throws {
        guard !allRepositories || !target.scope.owner.isEmpty else {
            throw GateError("Choisissez un groupe pour partager le jeton.")
        }
        guard store.enabled(.https), store.config.credential(for: target) == nil else { throw GateError("Les réglages ont changé. Relancez la commande Git.") }
        let query: [String: Any] = [
            kSecValuePersistentRef as String: reference,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let row = result as? [String: Any],
              (service == nil ? acceptsInternet(row) : row[kSecAttrService as String] as? String == service),
              row[kSecAttrAccount as String] as? String == account,
              let data = row[kSecValueData as String] as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw GateError("Lecture du trousseau impossible. Autorisez l’accès ou utilisez un autre jeton.")
        }
        guard selected.allSatisfy({ $0.group == group && store.config.credential(for: $0.target) == nil }) else {
            throw GateError("Les accès ont changé. Revérifiez les dépôts.")
        }
        let names = selected.isEmpty ? [target.repo] : selected.map { $0.target.repo }.sorted()
        let record = Credential(scope: target.scope, repositories: allRepositories ? [] : names,
                                account: account)
        try store.replace(nil, with: record, token: token)
    }
}
