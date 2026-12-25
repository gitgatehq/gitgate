import Foundation
import Security
import Testing
@testable import GitGate

/* Disposable entries using GCM's standard service name. The host is unique to each test. */
struct KeychainFixture {
    var host = "\(UUID().uuidString.lowercased()).invalid:8443"

    func request(_ path: String = "team/web.git", username: String? = nil, host: String? = nil) throws -> AccessRequest {
        let target = try #require(Destination(host: host ?? self.host, path: path))
        return AccessRequest(target: target, username: username, path: path)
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
            try store.activate([.https])
            defer { for item in store.config.credentials { try? Keychain.remove(item) } }
            let match = try #require(KeychainImport.matches(for: request, in: store.config).first)
            #expect(try workspace.load().credentials.isEmpty)
            let first = try TransportAccess.resolve(request: request, workspace: workspace,
                                                    interactive: true) { _, _, _ in
                try match.save(to: store)
            }
            #expect(try Keychain.read(first) == Data(secret.utf8))
            let again = try TransportAccess.resolve(request: request, workspace: workspace, interactive: false)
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
            try store.activate([.https])
            defer { for item in store.config.credentials { try? Keychain.remove(item) } }
            let match = try #require(KeychainImport.matches(for: request, in: store.config).first)
            try match.save(to: store, allRepositories: true)

            @MainActor func access(_ request: AccessRequest) throws -> Credential {
                try TransportAccess.resolve(request: request, workspace: workspace, interactive: false)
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
            try store.activate([.https])
            #expect(throws: GateError.self) { try match.save(to: store, allRepositories: true) }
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
            try store.activate([.https])
            #expect(throws: GateError.self) { try match.save(to: store) }
            #expect(try workspace.load().credentials.isEmpty)
        }
    }
}

extension KeychainImportTests {
    @Test func internetPasswordRequiresMatchingHTTPSPortAndPath() throws {
        let fixture = KeychainFixture()
        let key: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrServer as String: String(fixture.host.dropLast(5)),
            kSecAttrPort as String: 8443,
            kSecAttrProtocol as String: kSecAttrProtocolHTTPS,
            kSecAttrAuthenticationType as String: kSecAttrAuthenticationTypeDefault,
            kSecAttrPath as String: "team/web.git",
            kSecAttrAccount as String: "dev"
        ]
        let entry = key.merging([kSecValueData as String: Data("synthetic".utf8)]) { _, new in new }
        try #require(SecItemAdd(entry as CFDictionary, nil) == errSecSuccess)
        defer { SecItemDelete(key as CFDictionary) }
        let request = try fixture.request()
        let matches = KeychainImport.matches(for: request, in: Configuration())
        #expect(matches.map(\.account) == ["dev"])
        #expect(try KeychainImport.matches(for: fixture.request("team/api.git"), in: Configuration()).isEmpty)
        #expect(try KeychainImport.matches(for: fixture.request(host: String(fixture.host.dropLast(5))), in: Configuration()).isEmpty)
        try withWorkspace { workspace, _ in
            let store = Store(workspace: workspace)
            try store.activate([.https])
            defer { for item in store.config.credentials { try? Keychain.remove(item) } }
            try #require(matches.first).save(to: store)
            let saved = try #require(store.config.credentials.first)
            #expect(try Keychain.read(saved) == Data("synthetic".utf8))
            #expect(SecItemCopyMatching(key as CFDictionary, nil) == errSecSuccess)
        }
    }

    @Test func reviewLimitsSharedTokenToChosenDestinations() throws {
        let fixture = KeychainFixture()
        let remove = try fixture.add("dev")
        defer { remove() }
        try withWorkspace { workspace, _ in
            let store = Store(workspace: workspace)
            try store.activate([.https])
            defer { for item in store.config.credentials { try? Keychain.remove(item) } }
            let entries = try ["team/api.git", "team/app.git"].map { name in
                try #require(KeychainImport.matches(for: fixture.request(name), in: store.config).first)
            }
            try entries[0].save(to: store, selected: entries)
            #expect(store.config.credentials.count == 1)
            #expect(store.config.credentials.first?.repositories == ["api", "app"])
            #expect(try store.config.credential(for: fixture.request("team/other.git").target) == nil)
        }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor func importedTokenAndTwoProtectedBranchesRequestOnePushApproval() throws {
    let fixture = KeychainFixture()
    let cleanup = try fixture.add("dev")
    defer { cleanup() }
    let request = try fixture.request()
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        try store.activate([.https, .push])
        defer { for item in store.config.credentials { try? Keychain.remove(item) } }
        let match = try #require(KeychainImport.matches(for: request, in: store.config).first)
        try match.save(to: store)
        var config = try workspace.load()
        config.pushRules[request.target.path] = PushRule(branches: ["production": .touch, "release": .touch])
        try store.commit(config)
        let item = try TransportAccess.resolve(request: request, workspace: workspace, interactive: false)
        #expect(item == config.credentials.first)
        let zero = String(repeating: "0", count: 40)
        let sha = String(repeating: "a", count: 40)
        var body = Data()
        for branch in ["production", "release"] {
            body.append(try GitPackets.packet("\(zero) \(sha) refs/heads/\(branch)"))
        }
        body.append(GitPackets.flush)
        var approvals = 0
        try HTTPSAccess.review(body, target: request.target, config: config, trusted: Keychain.Policy(config),
                               git: workspace.git) { _, mode, updates, _ in
            #expect(mode == .touch)
            #expect(updates.count == 2)
            approvals += 1
        }
        #expect(approvals == 1)
    }
}
