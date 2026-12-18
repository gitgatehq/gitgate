import Foundation
import Security
import Testing
@testable import GitGate

/* Disposable entries using GCM's standard service name. The host is unique to each test. */
struct KeychainFixture {
    var host = "\(UUID().uuidString.lowercased()).invalid:8443"

    func request(_ path: String = "team/web.git", username: String? = nil, host: String? = nil) throws -> AccessRequest {
        let login = username.map { "username=\($0)\n" } ?? ""
        return try #require(AccessRequest(Data("protocol=https\nhost=\(host ?? self.host)\npath=\(path)\n\(login)\n".utf8)))
    }

    func add(_ account: String, path: String = "", token: String = "synthetic") throws -> () -> Void {
        let key: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "git:https://\(host)\(path)",
            kSecAttrAccount as String: account
        ]
        var entry = key
        entry[kSecValueData as String] = Data(token.utf8)
        try #require(SecItemAdd(entry as CFDictionary, nil) == errSecSuccess)
        return { SecItemDelete(key as CFDictionary) }
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor struct KeychainImportTests {
    @Test func exactRepositoryThenHostFilteredByUsername() throws {
        let fixture = KeychainFixture()
        let removeZ = try fixture.add("zoe")
        defer { removeZ() }
        let removeA = try fixture.add("alex")
        defer { removeA() }
        let removeRepo = try fixture.add("work", path: "/team/web.git")
        defer { removeRepo() }
        let removeOAuth = try fixture.add("oauth2")
        defer { removeOAuth() }
        func accounts(_ request: AccessRequest) -> [String] {
            KeychainImport.matches(for: request, in: Configuration()).map(\.account)
        }
        #expect(try accounts(fixture.request()) == ["work"])
        #expect(try accounts(fixture.request("team/api.git")) == ["alex", "zoe"])
        #expect(try accounts(fixture.request(username: "zoe")) == ["zoe"])
        #expect(try accounts(fixture.request(username: "other")).isEmpty)
        #expect(try accounts(fixture.request(host: "other." + fixture.host)).isEmpty)
        #expect(try accounts(fixture.request(host: String(fixture.host.dropLast(5)))).isEmpty)
    }

    @Test func importsOnlyAfterApprovalAndLeavesSourceIntact() throws {
        let fixture = KeychainFixture()
        let secret = UUID().uuidString
        let removeSource = try fixture.add("dev", token: secret)
        defer { removeSource() }
        let request = try fixture.request()
        try withWorkspace { workspace, _ in
            let store = Store(workspace: workspace)
            try store.connect(true)
            defer { for item in store.config.credentials { try? Keychain.remove(item) } }
            let match = try #require(KeychainImport.matches(for: request, in: store.config).first)
            #expect(try workspace.load().credentials.isEmpty)
            let first = try CredentialHelper.handle("get", request: request, workspace: workspace,
                                                    interactive: true) { _, _, _ in
                try match.save(to: store, biometric: false)
            }
            #expect(first == Data("username=dev\npassword=\(secret)\n\n".utf8))
            let again = try CredentialHelper.handle("get", request: request, workspace: workspace, interactive: false)
            #expect(again == first)
            let other = try fixture.request("team/api.git")
            #expect(store.config.credential(for: other.target) == nil)
            #expect(KeychainImport.matches(for: other, in: store.config).isEmpty)
            #expect(try Data(contentsOf: workspace.configURL).range(of: Data(secret.utf8)) == nil)
            let imported = try #require(store.config.credentials.first)
            try store.remove(imported)
            #expect(KeychainImport.matches(for: request, in: store.config) == [match])
        }
    }

    @Test func groupImportAppliesOnlyToDirectRepositories() throws {
        let fixture = KeychainFixture()
        let remove = try fixture.add("dev")
        defer { remove() }
        let request = try fixture.request("team/mobile/web.git")
        try withWorkspace { workspace, _ in
            let store = Store(workspace: workspace)
            try store.connect(true)
            defer { for item in store.config.credentials { try? Keychain.remove(item) } }
            let match = try #require(KeychainImport.matches(for: request, in: store.config).first)
            try match.save(to: store, biometric: false, allRepositories: true)

            @MainActor func access(_ request: AccessRequest) throws -> Data {
                try CredentialHelper.handle("get", request: request, workspace: workspace, interactive: false)
            }
            let first = try access(request)
            #expect(try access(fixture.request("team/mobile/api.git")) == first)
            #expect(try workspace.load().credentials.count == 1)
            for path in ["team/mobile/sub/api.git", "team/mobile2/api.git", "team/api.git"] {
                #expect(throws: GateError.self) { try access(fixture.request(path)) }
            }
            #expect(throws: GateError.self) { try access(fixture.request(request.path, host: "other." + fixture.host)) }
            #expect(throws: GateError.self) { try access(fixture.request(request.path, username: "other")) }
        }
    }

    @Test func rootImportCannotCoverAnEntireServer() throws {
        let fixture = KeychainFixture()
        let remove = try fixture.add("dev")
        defer { remove() }
        let request = try fixture.request("web.git")
        let match = try #require(KeychainImport.matches(for: request, in: Configuration()).first)
        try withWorkspace { workspace, _ in
            let store = Store(workspace: workspace)
            try store.connect(true)
            #expect(throws: GateError.self) { try match.save(to: store, biometric: false, allRepositories: true) }
            #expect(try workspace.load().credentials.isEmpty)
        }
    }

    @Test func missingSourceFailsWithoutSaving() throws {
        let fixture = KeychainFixture()
        let remove = try fixture.add("dev")
        defer { remove() }
        let request = try fixture.request()
        let match = try #require(KeychainImport.matches(for: request, in: Configuration()).first)
        remove()
        try withWorkspace { workspace, _ in
            let store = Store(workspace: workspace)
            try store.connect(true)
            #expect(throws: GateError.self) { try match.save(to: store, biometric: false) }
            #expect(try workspace.load().credentials.isEmpty)
        }
    }
}
