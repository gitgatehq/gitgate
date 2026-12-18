import Foundation
import Security

/* GCM's default macOS store uses a generic password per Git service and account.
   Discover only metadata for the exact HTTPS request, never the entire Keychain. */
struct KeychainImport: Hashable {
    let account: String
    private let service: String
    private let reference: Data
    private let target: Destination

    static func matches(for request: AccessRequest, in config: Configuration) -> [Self] {
        let target = request.target
        let host = target.scope.host
        guard config.credential(for: target) == nil,
              !host.hasPrefix("oauth-refresh-token."),
              let path = request.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return [] }

        let server = "git:https://\(host)"
        // GCM also uses a reserved path for OAuth refresh data.
        if path != "refresh_token" {
            let exact = matches(service: server + "/" + path, request: request)
            if !exact.isEmpty { return exact }
        }
        // Prefer GitGate's existing reuse prompt over copying the same host token again.
        guard request.reusable(in: config).isEmpty else { return [] }
        return matches(service: server, request: request)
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
    @MainActor func save(to store: Store, biometric: Bool, allRepositories: Bool = false) throws {
        guard !allRepositories || !target.scope.owner.isEmpty else {
            throw GateError("Choose a group to share a token across repositories.")
        }
        guard store.connected, store.config.credential(for: target) == nil,
              !biometric || Keychain.hasAppIdentity else { throw GateError("Settings changed. Retry the Git command.") }
        let query: [String: Any] = [
            kSecValuePersistentRef as String: reference,
            kSecReturnAttributes as String: true,
            kSecReturnData as String: true
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let row = result as? [String: Any],
              row[kSecAttrService as String] as? String == service,
              row[kSecAttrAccount as String] as? String == account,
              let data = row[kSecValueData as String] as? Data,
              let token = String(data: data, encoding: .utf8) else {
            throw GateError("Couldn’t read this Keychain entry. Allow access or use another token.")
        }
        let record = Credential(scope: target.scope, repositories: allRepositories ? [] : [target.repo],
                                account: account, biometric: biometric)
        try store.replace(nil, with: record, token: token)
    }
}
