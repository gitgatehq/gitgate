import Foundation
import LocalAuthentication
import Security

enum Keychain {
    struct MissingItem: LocalizedError {
        var errorDescription: String? { "This token is missing from Keychain. Replace it in Access." }
    }

    static var hasAppIdentity: Bool {
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.application-identifier" as CFString, nil) != nil
    }

    private static func query(_ credential: Credential) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "\(Bundle.main.bundleIdentifier ?? "eu.quandelia.gitgate").token",
            kSecAttrAccount as String: credential.key
        ]
        if credential.biometric { query[kSecUseDataProtectionKeychain as String] = true }
        return query
    }

    static func validate(_ token: String) throws {
        guard !token.isEmpty, token.utf8.count <= 8192,
              token.utf8.allSatisfy({ (33...126).contains($0) }) else {
            throw GateError("Enter a token without spaces or line breaks.")
        }
    }

    static func insert(_ token: String, for credential: Credential) throws {
        try validate(token)
        var request = query(credential)
        request[kSecAttrLabel as String] = "GitGate · \(credential.target)"
        request[kSecValueData as String] = Data(token.utf8)
        if credential.biometric {
            guard LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil),
                  let acl = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                            .biometryCurrentSet, nil) else {
                throw GateError("Touch ID must be available and enrolled on this Mac.")
            }
            request[kSecAttrAccessControl as String] = acl
        }
        try check(SecItemAdd(request as CFDictionary, nil))
    }

    static func read(_ item: Credential, reason: String? = nil) throws -> Data {
        var request = query(item)
        request[kSecReturnData as String] = true
        if item.biometric {
            let context = LAContext()
            context.localizedReason = reason ?? "Allow GitGate to provide the token for \(item.target)"
            request[kSecUseAuthenticationContext as String] = context
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { throw MissingItem() }
        try check(status)
        guard let data = result as? Data else { throw GateError("Missing Keychain item.") }
        return data
    }

    static func remove(_ item: Credential) throws {
        let status = SecItemDelete(query(item) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    // Exercise the same protected Keychain path as Git without adding an account to GitGate.
    static func testTouchID() throws {
        let item = Credential(scope: try Scope("gitgate.invalid"), repositories: ["test"],
                              account: "test", biometric: true)
        let sample = UUID().uuidString
        try insert(sample, for: item)
        let result = Result { try read(item, reason: "Test Touch ID with a temporary GitGate item") }
        try remove(item)
        guard try result.get() == Data(sample.utf8) else { throw GateError("Touch ID test failed.") }
    }

    private static func check(_ status: OSStatus) throws {
        if status == errSecUserCanceled { throw GateError("Authentication cancelled.") }
        if status == errSecMissingEntitlement {
            throw GateError("This build lacks Apple Keychain entitlements. Touch ID requires a provisioned build.")
        }
        if status != errSecSuccess {
            throw GateError("Keychain could not complete the request (\(status)).")
        }
    }
}
