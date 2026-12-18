import Foundation
import Testing
@testable import GitGate

private func sample() throws -> Configuration {
    let scope = try Scope("github.com/team")
    let profile = Identity(name: "Team", author: "Test \"Dev\"", email: "dev@example.org", scopes: [scope])
    let token = Credential(scope: scope, repositories: [], account: "test", biometric: false)
    return Configuration(credentials: [token], identities: [profile])
}

private func match(_ config: Configuration, host: String = "github.com", path: String = "team/code.git",
                   extra: String = "", scheme: String = "https") -> Credential? {
    let request = "protocol=\(scheme)\nhost=\(host)\npath=\(path)\n\(extra)\n"
    guard let input = AccessRequest(Data(request.utf8)), let item = config.credential(for: input.target),
          input.accepts(item.account), !item.expired else { return nil }
    return item
}

@Test func matchBoundaries() throws {
    let config = try sample()
    #expect(match(config) == config.credentials.first)
    #expect(match(config, scheme: "http") == nil)
    #expect(match(config, host: "github.com.example.org") == nil)
    #expect(match(config, host: "github.com:9090") == nil)
    #expect(match(config, extra: "username=other\n") == nil)
    #expect(match(config, extra: "host=example.org\n") == nil)
    for path in ["team2/code", "team", "team/", "team/..", "team/%2F", "team/a/b"] {
        #expect(match(config, path: path) == nil)
    }
}

@Test func expiredOverrideDoesNotFallBack() throws {
    var config = try sample()
    var token = config.credentials[0]
    token.id = UUID()
    token.repositories = ["code"]
    config.credentials.append(token)
    #expect(match(config) == token)
    config.credentials[1].expiry = .distantPast
    #expect(match(config) == nil)
    #expect(match(config, path: "team/another") == config.credentials.first)
    config.credentials.append(token)
    #expect(throws: GateError.self) { try config.validate() }
    #expect(match(config) == nil)
}

@Test func invalidDestinationsAndConfig() throws {
    #expect(Destination(remote: "https://user:example@example.org/a/b") == nil)
    #expect(Destination(remote: "https://example.org/a/b?token=sample") == nil)
    #expect(Destination(remote: "git@example.org:group/core.git")?.ssh == true)
    #expect(Destination(remote: "https://example.org:3000/group/core.git")?.scope.host == "example.org:3000")
    #expect(throws: GateError.self) { try Scope("github.com/org\n[include]") }
    var config = try sample()
    config.identities.append(config.identities[0])
    #expect(throws: GateError.self) { try config.validate() }
}

/* Real Git with a disposable HOME and no network. */

func withWorkspace(_ body: (Workspace, URL) throws -> Void) throws {
    let temp = FileManager.default.temporaryDirectory.appending(path: "GitGate test's \(UUID())", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let file = temp.appending(path: "global.gitconfig")
    let git = Git(home: temp, globalFile: file)
    let workspace = Workspace(directory: temp.appending(path: "settings"), executable: temp.appending(path: "app").path, git: git)
    let repo = temp.appending(path: "checkout", directoryHint: .isDirectory)
    _ = try git.run(["init", "-q", repo.path])
    try body(workspace, repo)
}

@Test func realGitIntegration() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        var config = try sample()
        config.folders = [repo.path, git.home.path]
        _ = try git.run(["config", "--global", "user.email", "personal@example.org"])
        _ = try git.run(["config", "--global", "--add", "include.path", "other.inc"])
        try workspace.save(config)
        #expect(try workspace.load() == config)
        #expect(try !git.isConnected(to: workspace.includeURL))
        try git.connect(true, to: workspace.includeURL)
        try git.connect(true, to: workspace.includeURL)
        #expect(try git.isConnected(to: workspace.includeURL))
        _ = try git.run(["remote", "add", "origin", "https://github.com/team/app.git"], in: repo)
        let scan = git.scan(config)
        #expect(scan.rows.count == 1, "\(scan.rows.map(\.id))")
        let row = try #require(scan.rows.first)
        #expect(row.author == config.identities[0].author)
        #expect(row.status(config, connected: true) == .matched)
        _ = try git.run(["config", "--local", "user.email", "local@example.org"], in: repo)
        #expect(try git.inspect(repo, config: config).first?.status(config, connected: true) == .email)
        _ = try git.run(["remote", "set-url", "--push", "origin", "git@example.org:other/project.git"], in: repo)
        #expect(try git.inspect(repo, config: config).first?.target?.ssh == true)
        try git.connect(false, to: workspace.includeURL)
        #expect(try git.run(["config", "--global", "--get-all", "include.path"]) == "other.inc\n")
        #expect(try git.inspect(repo, config: config).first?.email == "local@example.org")
    }
}

@Test func identityFollowsExactGroupWithOrWithoutUsername() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        let team = try Scope("git.example.org:8443/team/mobile")
        let profile = Identity(name: "Team", author: "Dev", email: "work@example.org", scopes: [team])
        try workspace.save(Configuration(identities: [profile]))
        try git.connect(true, to: workspace.includeURL)
        func email(_ remote: String) throws -> String {
            _ = try git.run(["config", "remote.origin.url", remote], in: repo)
            return try git.run(["config", "user.email"], in: repo, optional: true)
        }
        #expect(try email("https://\(team.path)/repo.git") == "work@example.org\n")
        #expect(try email("https://dev@\(team.path)/repo.git") == "work@example.org\n")
        #expect(try email("https://dev@\(team.path)/child/repo.git") == "")
        #expect(try email("https://dev@\(team.path)2/repo.git") == "")
        #expect(try email("https://dev@git.example.org/team/mobile/repo.git") == "")
    }
}

@Test func realHelperDispatchAndIsolation() throws {
    try withWorkspace { workspace, repo in
        let config = Configuration()
        let stub = """
        #!/bin/sh
        [ "$1" = "--credential-helper" ] && [ "$2" = "get" ] || exit 1
        grep -qx 'path=team/subgroup/code.git' || exit 1
        printf 'username=fixture\\npassword=synthetic\\n\\n'
        """
        try stub.write(toFile: workspace.executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workspace.executable)
        let git = workspace.git
        _ = try git.run(["config", "--global", "credential.helper", "!printf 'username=other\\npassword=test\\n\\n'"])
        _ = try git.run(["config", "--global", "credential.https://git.local.helper", ""])
        _ = try git.run(["config", "--global", "--add", "credential.https://git.local.helper",
                         "!printf 'username=previous\\npassword=test\\n\\n'"])
        try workspace.save(config)
        try git.connect(true, to: workspace.includeURL)
        func dispatch(_ host: String, scheme: String = "https") throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["credential", "fill"]
            process.currentDirectoryURL = repo
            process.environment = ["HOME": git.home.path, "GIT_CONFIG_GLOBAL": git.globalFile!.path,
                                   "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_TERMINAL_PROMPT": "0"]
            let input = Pipe(), output = Pipe()
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            try input.fileHandleForWriting.write(contentsOf: Data("protocol=\(scheme)\nhost=\(host)\npath=team/subgroup/code.git\n\n".utf8))
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }
        for host in ["gitlab.com", "github.com", "forge.example.org:8443", "git.local", "bitbucket.org"] {
            #expect(try dispatch(host).contains("username=fixture"))
        }
        #expect(try dispatch("example.org", scheme: "http").contains("username=other"))
        #expect(try dispatch("example.org", scheme: "ssh").contains("username=other"))
        try git.connect(false, to: workspace.includeURL)
        #expect(try dispatch("gitlab.com").contains("username=other"))
        #expect(try dispatch("git.local").contains("username=previous"))
    }
}

@Test func multipleRemotesAreVisible() throws {
    try withWorkspace { workspace, repo in
        var config = try sample()
        let scope = try Scope("git.example.org/work")
        config.identities.append(Identity(name: "Work", author: "Dev", email: "work@example.org", scopes: [scope]))
        try workspace.save(config)
        try workspace.git.connect(true, to: workspace.includeURL)
        _ = try workspace.git.run(["remote", "add", "origin", "https://github.com/team/app.git"], in: repo)
        _ = try workspace.git.run(["remote", "add", "other", "git@git.example.org:work/app.git"], in: repo)
        let rows = try workspace.git.inspect(repo, config: config)
        #expect(rows.count == 2)
        #expect(rows.allSatisfy { $0.status(config, connected: true) == .conflict })
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
func disposableKeychainEntry() throws {
    let item = Credential(scope: try Scope("example.invalid/sample"), repositories: ["fixture"], account: "test", biometric: false)
    let placeholder = UUID().uuidString
    try Keychain.insert(placeholder, for: item)
    defer { try? Keychain.remove(item) }
    #expect(try Keychain.read(item) == Data(placeholder.utf8))
    var changed = item
    changed.scope = try Scope("example.invalid/another")
    #expect(throws: Keychain.MissingItem.self) { try Keychain.read(changed) }
    try Keychain.remove(item)
    #expect(throws: Keychain.MissingItem.self) { try Keychain.read(item) }
}

@Test @MainActor func localEmailRequiresAnUnchangedSelection() throws {
    try withWorkspace { workspace, repo in
        let config = try sample()
        let git = workspace.git
        try workspace.save(config)
        try git.connect(true, to: workspace.includeURL)
        _ = try git.run(["remote", "add", "origin", "https://github.com/team/fixture.git"], in: repo)
        _ = try git.run(["config", "--local", "user.email", "old@example.org"], in: repo)
        let store = Store(workspace: workspace)
        let old = try #require(git.inspect(repo, config: config).first)
        _ = try git.run(["config", "--local", "user.email", "new@example.org"], in: repo)
        #expect(throws: GateError.self) { try store.useProfileEmail(old, profile: config.identities[0]) }
        let current = try #require(git.inspect(repo, config: config).first)
        #expect(current.email == "new@example.org")
        try store.useProfileEmail(current, profile: config.identities[0])
        #expect(try git.inspect(repo, config: config).first?.email == config.identities[0].email)
    }
}

@Test @MainActor func organizationFilterAcrossServers() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        #expect(store.config == Configuration())
        #expect(store.organizations.isEmpty)
        #expect(!store.connected)
        #expect(!FileManager.default.fileExists(atPath: workspace.configURL.path))

        let initial = try sample()
        var config = initial
        let otherServer = try Scope("git.example.org/team")
        config.identities[0].scopes.append(otherServer)
        let api = Credential(scope: otherServer, repositories: ["api"], account: "dev", biometric: false)
        let personal = Credential(scope: try Scope("git.example.org/personal"), repositories: [], account: "dev", biometric: false)
        config.credentials += [api, personal]
        try store.commit(config)

        #expect(store.organizations == ["personal", "team"])
        store.filter = "team"
        #expect(store.credentials == [config.credentials[0], api])
        #expect(store.profiles == config.identities)
        #expect(store.knownRepositories(for: config.identities[0]).map(\.path) == ["git.example.org/team/api"])
        store.filter = "personal"
        #expect(store.credentials == [personal])
        #expect(store.profiles.isEmpty)
        try store.commit(initial)
        #expect(store.filter.isEmpty)
    }
}
