import Foundation
import Testing
@testable import GitGate

/* Work with real Git config files in a disposable HOME. */
@Test @MainActor func editDefaultAndKeepOverrides() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        let store = Store(workspace: workspace)
        let global = GitAuthor(name: "A \"Quoted\" Author", email: "private@example.org")
        _ = try git.run(["config", "--global", "init.defaultBranch", "main"])
        try store.saveGlobal(global)
        #expect(try git.globalAuthor() == global)
        #expect(try git.run(["config", "user.email"], in: repo) == global.email + "\n")
        _ = try git.run(["remote", "add", "origin", "git@github.com:team/code.git"], in: repo)
        _ = try git.run(["config", "--local", "user.email", "local@example.org"], in: repo)
        try store.saveGlobal(GitAuthor(name: "Second", email: "second@example.org"))
        #expect(try git.run(["config", "user.email"], in: repo) == "local@example.org\n")
        #expect(try git.run(["config", "user.name"], in: repo) == "Second\n")
        try store.activate([])
        #expect(try git.run(["config", "user.name"], in: repo) == "Second\n")
        #expect(try git.run(["config", "init.defaultBranch"], in: repo) == "main\n")
        #expect(try !git.isConnected(to: workspace.includeURL))
    }
}

@Test @MainActor func rejectInvalidAndStaleEdits() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        let valid = GitAuthor(name: "Local", email: "here@example.com")
        try store.saveGlobal(valid)
        #expect(try !workspace.git.isConnected(to: workspace.includeURL))
        #expect(throws: GateError.self) {
            try store.saveGlobal(GitAuthor(name: "Name\nbad", email: valid.email))
        }
        #expect(store.global == valid)
        _ = try workspace.git.run(["config", "--global", "user.email", "external@example.org"])
        #expect(throws: GateError.self) { try store.saveGlobal(valid) }
        #expect(try workspace.git.globalAuthor().email == "external@example.org")
        let another = Store(workspace: workspace)
        try another.commit(Configuration(folders: ["/tmp"]))
        #expect(throws: GateError.self) { try store.commit(Configuration()) }
        #expect(try workspace.load().folders == ["/tmp"])
    }
}

@Test func groupBoundariesAndRootRepositories() throws {
    let scope = try Scope("git.example.org:8443/team/mobile")
    let shared = Credential(scope: scope, repositories: [], account: "user+git@work.example")
    let root = Credential(scope: try Scope("git.example.org"), repositories: ["solo"], account: "dev")
    let config = Configuration(credentials: [shared, root])
    try config.validate()
    func lookup(_ remote: String) throws -> Credential? {
        config.credential(for: try #require(Destination(remote: remote)))
    }
    #expect(try lookup("https://git.example.org:8443/team/mobile/web.git") == shared)
    #expect(try lookup("https://git.example.org:8443/team/mobile/deep/web.git") == nil)
    #expect(try lookup("https://git.example.org:8443/team/mobile2/web.git") == nil)
    #expect(try lookup("https://git.example.org/team/mobile/web.git") == nil)
    #expect(try lookup("https://git.example.org:8443/team/web.git") == nil)
    #expect(try lookup("https://git.example.org/solo.git") == root)
    #expect(try lookup("https://git.example.org/other.git") == nil)
    #expect(try lookup("https://git.example.org:8443/other/mobile/web.git") == nil)
    #expect(try lookup("https://git.example.org.evil.test:8443/team/mobile/web.git") == nil)
    var tooBroad = root
    tooBroad.repositories = []
    #expect(throws: GateError.self) { try Configuration(credentials: [tooBroad]).validate() }
    for path in ["a//b/repo", "a/../repo", "a/./repo", "/repo", "a/*/repo", "a/../b/repo"] {
        #expect(Destination(host: scope.host, path: path) == nil)
    }
}

@Test func unknownServerUsesGitOnly() async throws {
    for host in ["gitlab.com.example.org", "github.com.test", "git.example.org:8443", "git", "bitbucket.org"] {
        #expect(Provider.suggested(for: host) == .git)
        #expect(Provider.choices(for: host) == [.git, .gitlab, .forgejo])
        #expect(throws: GateError.self) { try Provider.github.request("fixture", host: host) }
    }
    let scope = try Scope("forge.example.org/team")
    #expect(Provider.choices(for: "gitlab.com") == [.git, .gitlab])
    #expect(Provider.choices(for: "github.com") == [.git, .github])
    let item = Credential(scope: scope, repositories: ["repo"], account: "x-token-auth")
    #expect(try Provider.git.request("test", host: scope.host) == nil)
    #expect(Provider.git.createURL(for: scope) == nil)
    let prepared = try await Provider.git.prepare(item, token: "test")
    #expect(prepared == item)
    #expect(!Scope.validAccount("alice\nhost=elsewhere"))
    #expect(!Scope.validAccount(""))
}

/* Simulate the documented provider responses. No request goes to an external server. */
private func response(_ code: Int, _ headers: [String: String] = [:]) throws -> HTTPURLResponse {
    try #require(HTTPURLResponse(url: URL(string: "https://example.org")!, statusCode: code,
                                 httpVersion: nil, headerFields: headers))
}

@Test func githubMetadataAndValidation() throws {
    let draft = Credential(scope: try Scope("github.com/sample"), repositories: ["web"], account: "", provider: .github)
    let provider = Provider.suggested(for: draft.scope.host)
    let request = try #require(try provider.request("synthetic", host: draft.scope.host))
    #expect(request.url?.absoluteString == "https://api.github.com/user")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic")
    #expect(provider.createURL(for: draft.scope)?.absoluteString.contains("target_name=sample") == true)
    #expect(throws: GateError.self) { try provider.request("invalid\nheader", host: draft.scope.host) }
    let body = Data(#"{"login":"developer"}"#.utf8)
    let headers = ["github-authentication-token-expiration": "2099-01-02 04:00:00 +0200"]
    let item = try provider.account(draft, data: body, response: response(200, headers))
    #expect(item.expiry == ISO8601DateFormatter().date(from: "2099-01-02T02:00:00Z"))
    #expect(item.account == "developer")
    for code in [301, 401, 403, 429, 500] {
        let http = try response(code)
        #expect(throws: GateError.self) { try provider.account(draft, data: body, response: http) }
    }
    #expect(throws: GateError.self) { try provider.account(draft, data: Data(), response: response(200)) }
    let expired = try response(200, ["GitHub-Authentication-Token-Expiration": "2000-01-01T00:00:00Z"])
    #expect(throws: GateError.self) { try provider.account(draft, data: body, response: expired) }
}

@Test func forgejoKeepsHostAndUnknownExpiry() throws {
    let draft = Credential(scope: try Scope("forge.example.org:9443/team"), repositories: [], account: "", provider: .forgejo)
    let provider = Provider.forgejo
    let request = try #require(try provider.request("placeholder", host: draft.scope.host))
    #expect(request.url?.absoluteString == "https://forge.example.org:9443/api/v1/user")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "token placeholder")
    #expect(provider.createURL(for: draft.scope)?.absoluteString == "https://forge.example.org:9443/user/settings/applications")
    let item = try provider.account(draft, data: Data(#"{"login":"test"}"#.utf8), response: response(200))
    #expect(item.expiry == nil)
    #expect(item.account == "test")
}

@Test func gitlabAccountAndExpiration() throws {
    let draft = Credential(scope: try Scope("git.example.org:8443/team/mobile"), repositories: ["web"],
                           account: "", provider: .gitlab)
    #expect(Provider.suggested(for: "gitlab.com") == .gitlab)
    let request = try #require(try Provider.gitlab.request("test", host: draft.scope.host))
    #expect(request.url?.absoluteString == "https://git.example.org:8443/api/v4/user")
    var verified = try Provider.gitlab.account(draft, data: Data(#"{"username":"dev"}"#.utf8), response: response(200))
    #expect(verified.account == "dev")
    try Provider.applyGitLabMetadata(Data(#"{"expires_at":"2099-01-02","active":true}"#.utf8), to: &verified)
    #expect(verified.expiry == ISO8601DateFormatter().date(from: "2099-01-02T00:00:00Z"))
    #expect(throws: GateError.self) {
        try Provider.applyGitLabMetadata(Data(#"{"active":false}"#.utf8), to: &verified)
    }
}

@Test func reminderTiming() {
    let now = Date()
    #expect(ExpiryAlerts.interval(until: now, now: now) == nil)
    #expect(ExpiryAlerts.interval(until: now + 8 * 86400, now: now) == 86400)
    #expect(ExpiryAlerts.interval(until: now + 3600, now: now) == 5)
}

@Test func exactScopeAndSharedToken() throws {
    let team = try Scope("github.com/team")
    let group = Credential(scope: team, repositories: [], account: "test")
    let limited = Credential(scope: team, repositories: ["web", "app"], account: "test")
    var config = Configuration(credentials: [group, limited])
    func matching(_ name: String) throws -> Credential? {
        config.credential(for: try #require(Destination(remote: "https://github.com/team/\(name).git")))
    }
    try config.validate()
    #expect(try matching("web") == limited)
    #expect(try matching("app") == limited)
    #expect(try matching("api") == group)
    var changed = limited
    changed.repositories.append("api")
    #expect(changed.key != limited.key)
    changed.id = UUID()
    config.credentials.append(changed)
    #expect(throws: GateError.self) { try config.validate() }
}

/* Exercise authenticated discovery with the test Keychain and no network. */
@MainActor func pushCredential(_ request: AccessRequest, workspace: Workspace, interactive: Bool,
                               prompt: @MainActor (Workspace, AccessRequest, Credential?) throws -> Void = { _, _, _ in
                                   Issue.record("Unexpected login")
                               }) throws -> Credential {
    let (access, _) = try RemoteTransport.discover(request, workspace: workspace, push: true,
                                                    interactive: interactive, probe: { access in
        try Keychain.requireItem(#require(access.item))
        return Data()
    }, prompt: prompt)
    return try #require(access.item)
}

@Test @MainActor func cancelledAndNoninteractiveRequestsFailClosed() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        try store.activate([.https])
        var prompts = 0
        @MainActor func request(_ host: String, interactive: Bool) throws {
            let input = AccessRequest(target: try #require(Destination(host: host, path: "team/web.git")))
            _ = try pushCredential(input, workspace: workspace, interactive: interactive) { _, _, _ in
                prompts += 1
                throw GateError("Cancelled")
            }
        }
        #expect(throws: GateError.self) { try request("other.example.org", interactive: false) }
        #expect(throws: GateError.self) { try request("github.com", interactive: false) }
        #expect(prompts == 0)
        #expect(throws: GateError.self) { try request("other.example.org", interactive: true) }
        #expect(prompts == 1)
        #expect(try workspace.load().credentials.isEmpty)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor func firstRequestReuseRejectRenewAndRemove() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        try store.activate([.https])
        let first = UUID().uuidString
        let second = UUID().uuidString
        var prompts = 0
        var saved: [Credential] = []
        defer { for item in saved { try? Keychain.remove(item) } }
        @MainActor func request(_ repo: String = "web") throws -> Credential {
            let input = AccessRequest(target: try #require(Destination(host: "github.com", path: "team/\(repo).git")))
            return try pushCredential(input, workspace: workspace, interactive: true) { _, request, old in
                prompts += 1
                let token = Credential(scope: request.target.scope, repositories: [], account: "test")
                saved.append(token)
                try store.replace(old, with: token, token: old == nil ? first : second)
            }
        }
        let initial = try request()
        #expect(try Keychain.read(initial) == Data(first.utf8))
        #expect(try request("api") == initial)
        #expect(prompts == 1)
        try workspace.record(.accepted, for: saved.last!, repo: "web")
        try workspace.record(.rejected, for: saved.last!, repo: "web")
        #expect(workspace.activity(saved[0].id).rejected == ["web"])
        #expect(try request("api") == initial)
        #expect(prompts == 1)
        let renewed = try request()
        #expect(prompts == 2)
        #expect(renewed != initial)
        #expect(try request("api") == renewed)
        #expect(throws: Keychain.MissingItem.self) { try Keychain.read(saved[0]) }
        try workspace.record(.accepted, for: saved.last!, repo: "web")
        try workspace.record(.rejected, for: saved.last!, repo: "web")
        try workspace.record(.accepted, for: saved.last!, repo: "web")
        #expect(workspace.activity(saved[1].id).rejected.isEmpty)
        let metadata = try Data(contentsOf: workspace.configURL)
        #expect(metadata.range(of: Data(first.utf8)) == nil && metadata.range(of: Data(second.utf8)) == nil)
        try store.remove(saved[1])
        #expect(throws: Keychain.MissingItem.self) { try Keychain.read(saved[1]) }
    }
}

@Test @MainActor func lockedGlobalFileIsLeftAlone() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        try store.saveGlobal(GitAuthor(name: "Original", email: "work@example.org"))
        let file = try #require(workspace.git.globalFile)
        let before = try Data(contentsOf: file)
        let lock = file.appendingPathExtension("lock")
        try Data("busy".utf8).write(to: lock)
        #expect(throws: GateError.self) {
            try store.saveGlobal(GitAuthor(name: "Next", email: "new@example.org"))
        }
        #expect(try Data(contentsOf: file) == before)
        #expect(try Data(contentsOf: lock) == Data("busy".utf8))
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor func missingSecretOffersRepairOnlyForTheRightAccount() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        try store.activate([.https])
        let item = Credential(scope: try Scope("github.com/team"), repositories: ["web"], account: "test")
        var config = store.config
        config.credentials = [item]
        try store.commit(config)
        var prompts = 0
        for account in ["wrong", "test"] {
            let input = AccessRequest(target: try #require(Destination(host: "github.com", path: "team/web.git")), username: account)
            #expect(throws: GateError.self) {
                try pushCredential(input, workspace: workspace, interactive: true) { _, _, previous in
                    #expect(account == "test")
                    #expect(previous == item)
                    prompts += 1
                    throw GateError("Cancelled")
                }
            }
        }
        #expect(prompts == 1)
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
@MainActor func switchRepositoryTokenAndRestoreInheritance() async throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let workspace = Workspace(directory: directory, executable: "/tmp/example", git: Git(home: directory, globalFile: directory.appending(path: "global.gitconfig")))
    let store = Store(workspace: workspace, helper: true)
    defer {
        for item in store.config.credentials { try? Keychain.remove(item) }
        try? FileManager.default.removeItem(at: directory)
    }
    let scope = try Scope("git.example.invalid/team")
    let target = try #require(Destination(remote: "https://git.example.invalid/team/web"))
    let shared = Credential(scope: scope, repositories: [], account: "team")
    let personal = Credential(scope: scope, repositories: ["web"], account: "personal")
    let work = Credential(scope: scope, repositories: ["api"], account: "work")
    for item in [shared, personal, work] {
        try store.replace(nil, with: item, token: UUID().uuidString)
    }
    let secret = try Keychain.read(work)
    try await store.associate(work, to: target)
    let assigned = try #require(workspace.load().credential(for: target))
    #expect(try Keychain.read(assigned) == secret)
    #expect(assigned.assigned.sorted() == ["api", "web"])
    try await store.associate(shared, to: target)
    #expect(try workspace.load().credential(for: target)?.id == shared.id)
    let previous = try #require(store.config.credentials.first { $0.id == personal.id })
    try await store.associate(previous, to: target)
    #expect(try workspace.load().credential(for: target)?.id == personal.id)
}
