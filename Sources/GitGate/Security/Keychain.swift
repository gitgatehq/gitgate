import Foundation
import Security

enum Keychain {
    struct MissingItem: LocalizedError {
        var errorDescription: String? { "Jeton absent du trousseau. Remplacez-le dans Comptes." }
    }

    static var hasAppIdentity: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) != nil
    }

    private static func query(_ key: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "eu.quandelia.gitgate.transport",
            kSecAttrAccount as String: key,
            kSecUseDataProtectionKeychain as String: true
        ]
        #if DEBUG
        // Disposable test items never share the release vault.
        if Bundle.main.bundleURL.pathExtension != "app" {
            query[kSecAttrService as String] = "gitgate.test.transport"
            query.removeValue(forKey: kSecUseDataProtectionKeychain as String)
        }
        #endif
        return query
    }

    static func validate(_ token: String) throws {
        guard !token.isEmpty, token.utf8.count <= 8192,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw GateError("Le jeton ne peut contenir ni espace ni retour à la ligne.")
        }
    }

    static func insert(_ token: String, for credential: Credential) throws {
        if credential.oauth != nil {
            try JSONDecoder().decode(OAuthSession.self, from: Data(token.utf8)).validate()
        } else {
            try validate(token)
        }
        var request = query(credential.key)
        request[kSecAttrLabel as String] = "GitGate · \(credential.target)"
        request[kSecValueData as String] = Data(token.utf8)
        #if !DEBUG
        request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        #endif
        try check(SecItemAdd(request as CFDictionary, nil))
    }

    static func rotate(_ session: OAuthSession, for item: Credential) throws {
        let attributes = [kSecValueData as String: try JSONEncoder().encode(session)]
        try check(SecItemUpdate(query(item.key) as CFDictionary, attributes as CFDictionary))
    }

    static func requireItem(_ item: Credential) throws {
        let status = SecItemCopyMatching(query(item.key) as CFDictionary, nil)
        if status == errSecItemNotFound { throw MissingItem() }
        try check(status)
    }

    static func read(_ item: Credential) throws -> Data { try data(item.key) }

    private static func data(_ key: String) throws -> Data {
        var request = query(key)
        request[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { throw MissingItem() }
        try check(status)
        guard let data = result as? Data else { throw GateError("Élément du trousseau introuvable.") }
        return data
    }

    static func remove(_ item: Credential) throws {
        let status = SecItemDelete(query(item.key) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    /* Keep an independent copy of the active policy in the signed app’s vault.
       A missing record never authorizes a transport request. */
    struct Policy: Codable, Equatable {
        let rules: [String: PushRule]
        let active: Bool

        init(_ config: Configuration) {
            rules = config.pushRules
            active = config.includes(.push)
        }

        static func current() throws -> Policy? {
            do { return try JSONDecoder().decode(Self.self, from: data("policy")) }
            catch is MissingItem { return nil }
        }

        func save() throws {
            let attributes = [kSecValueData as String: try JSONEncoder().encode(self)]
            var request = query("policy")
            let status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
            if status != errSecItemNotFound { return try check(status) }
            request[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            request[kSecValueData as String] = attributes[kSecValueData as String]
            try check(SecItemAdd(request as CFDictionary, nil))
        }
    }

    private static func check(_ status: OSStatus) throws {
        if status == errSecUserCanceled { throw GateError("Authentification annulée.") }
        if status == errSecMissingEntitlement {
            throw GateError("Le trousseau privé nécessite une version signée avec profil Apple.")
        }
        if status != errSecSuccess {
            throw GateError("Échec de la demande au trousseau (\(status)).")
        }
    }
}
