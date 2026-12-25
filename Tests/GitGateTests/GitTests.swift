import Foundation
import Testing
@testable import GitGate

private func sample() throws -> Configuration {
    let scope = try Scope("github.com/team")
    let token = Credential(scope: scope, repositories: [], account: "test")
    return Configuration(credentials: [token])
}

private func match(_ config: Configuration, host: String = "github.com", path: String = "team/code.git",
                   username: String? = nil, scheme: String = "https") -> Credential? {
    guard scheme == "https", let target = Destination(host: host, path: path),
          let item = config.credential(for: target),
          AccessRequest(target: target, username: username).accepts(item.account), !item.expired else { return nil }
    return item
}

@Test func matchBoundaries() throws {
    let config = try sample()
    #expect(match(config) == config.credentials.first)
    #expect(match(config, scheme: "http") == nil)
    #expect(match(config, host: "github.com.example.org") == nil)
    #expect(match(config, host: "github.com:9090") == nil)
    #expect(match(config, username: "other") == nil)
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
    config.credentials.append(config.credentials[0])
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
        #expect(row.email == "personal@example.org")
        #expect(row.status(config, connected: true) == .matched)
        _ = try git.run(["config", "--local", "user.email", "local@example.org"], in: repo)
        #expect(try git.inspect(repo).first?.status(config, connected: true) == .matched)
        _ = try git.run(["remote", "set-url", "--push", "origin", "git@example.org:other/project.git"], in: repo)
        #expect(try git.inspect(repo).first?.target?.ssh == true)
        try git.connect(false, to: workspace.includeURL)
        #expect(try git.run(["config", "--global", "--get-all", "include.path"]) == "other.inc\n")
        #expect(try git.inspect(repo).first?.email == "local@example.org")
    }
}

@Test func realHelperDispatchAndIsolation() throws {
    try withWorkspace { workspace, repo in
        let config = try sample()
        let git = workspace.git
        _ = try git.run(["config", "--global", "credential.helper", "!printf 'username=other\\npassword=test\\n\\n'"])
        _ = try git.run(["config", "--global", "credential.https://git.local.helper", ""])
        _ = try git.run(["config", "--global", "--add", "credential.https://git.local.helper",
                         "!printf 'username=previous\\npassword=test\\n\\n'"])
        try workspace.save(config)
        try git.connect(true, to: workspace.includeURL)
        func dispatch(_ host: String, scheme: String = "https") throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: git.executable)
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
        #expect(try dispatch("github.com").contains("username=other"))
        #expect(try !String(contentsOf: workspace.includeURL, encoding: .utf8).contains("credential"))
        _ = try git.run(["remote", "add", "origin", "https://github.com/team/app.git"], in: repo)
        #expect(try git.run(["remote", "get-url", "origin"], in: repo) == "gitgate://github.com/team/app.git\n")
        #expect(try dispatch("example.org", scheme: "http").contains("username=other"))
        #expect(try dispatch("example.org", scheme: "ssh").contains("username=other"))
        try git.connect(false, to: workspace.includeURL)
        #expect(try dispatch("gitlab.com").contains("username=other"))
        #expect(try dispatch("git.local").contains("username=previous"))
    }
}

@Test func multipleRemotesAreVisible() throws {
    try withWorkspace { workspace, repo in
        let config = try sample()
        try workspace.save(config)
        try workspace.git.connect(true, to: workspace.includeURL)
        _ = try workspace.git.run(["remote", "add", "origin", "https://github.com/team/app.git"], in: repo)
        _ = try workspace.git.run(["remote", "add", "other", "git@git.example.org:work/app.git"], in: repo)
        let rows = try workspace.git.inspect(repo)
        #expect(rows.count == 2)
        #expect(Set(rows.map { $0.status(config, connected: true) }) == [.matched, .ssh])
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1"))
func disposableKeychainEntry() throws {
    let item = Credential(scope: try Scope("example.invalid/sample"), repositories: ["fixture"], account: "test")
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

@Test func localAuthorIsAtomicAndRejectsStaleEdits() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        let before = try #require(git.inspect(repo).first)
        let author = GitAuthor(name: "Author", email: "author@example.org")
        try git.setAuthor(author, for: before)
        let after = try #require(git.inspect(repo).first)
        #expect(after.author == author.name && after.email == author.email)
        #expect(throws: GateError.self) { try git.setAuthor(author, for: before) }
        #expect(try git.globalAuthor() == GitAuthor())
    }
}

@Test func explicitFolderAndStyleSurviveReload() throws {
    try withWorkspace { workspace, _ in
        let url = workspace.directory.appending(path: "notes", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        let config = Configuration(folders: [url.path], styles: [url.path: ProjectStyle(symbol: "terminal", tint: "mint")])
        try workspace.save(config)
        #expect(try workspace.load() == config)
        #expect(workspace.git.scan(config).rows.first?.initialized == false)
    }
}

@Test @MainActor func removingProjectKeepsCheckoutAndPreventsRediscovery() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        let sibling = git.home.appending(path: "sibling", directoryHint: .isDirectory)
        _ = try git.run(["init", "-q", sibling.path])
        _ = try git.run(["remote", "add", "origin", "https://github.com/team/app.git"], in: repo)
        _ = try git.run(["remote", "add", "backup", "https://github.com/team/backup.git"], in: repo)

        let config = Configuration(folders: [git.home.path, repo.path],
                                   styles: [repo.path: ProjectStyle()],
                                   pushRules: ["github.com/team/app": PushRule(mode: .ask)])
        try workspace.save(config)
        let store = Store(workspace: workspace, helper: true)
        let row = try #require(git.inspect(repo).first)
        try store.removeProject(row)

        let saved = try workspace.load()
        #expect(saved.folders == [git.home.path])
        #expect(saved.styles[repo.path] == nil)
        #expect(saved.pushRules == config.pushRules)
        #expect(git.scan(saved).rows.map(\.directory.path) == [sibling.resolvingSymlinksInPath().path])
        #expect(try git.inspect(repo).count == 2)
    }
}

@Test @MainActor func independentIntegrations() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        func value(_ key: String) throws -> String {
            try git.run(["config", "--get", key], in: repo, optional: true)
        }
        _ = try git.run(["config", "--global", "credential.helper", "existing"])
        _ = try git.run(["remote", "add", "origin", "git@github.com:team/code.git"], in: repo)
        var config = try sample()
        config.pushRules = ["github.com/team/code": PushRule(mode: .ask)]
        config.integrations = [.push]
        try workspace.save(config)
        try git.connect(true, to: workspace.includeURL)
        let store = Store(workspace: workspace)
        #expect(store.integrations == [.push])
        #expect(try value("hook.gitgate.event") == "pre-push\n")
        #expect(try value("credential.https://.helper").isEmpty)
        #expect(try value("credential.helper") == "existing\n")
        #expect(try value("user.email").isEmpty)
        let request = AccessRequest(target: try #require(Destination(remote: "https://github.com/team/code")))
        #expect(throws: GateError.self) {
            try TransportAccess.resolve(request: request, workspace: workspace, interactive: true) { _, _, _ in
                Issue.record("Disabled HTTPS must not prompt")
            }
        }

        try store.activate([.https])
        #expect(try value("user.email").isEmpty)
        #expect(try workspace.load().pushRules == config.pushRules)
        #expect(Store(workspace: workspace).integrations == [.https])
        try store.activate([])
        #expect(try !git.isConnected(to: workspace.includeURL))
        #expect(try value("credential.helper") == "existing\n")
        try store.activate([.push])
        #expect(try value("hook.gitgate.event") == "pre-push\n")
        #expect(try value("credential.https://.helper").isEmpty)
        #expect(try value("user.email").isEmpty)
    }
}

@Test @MainActor func movedAppRequiresExplicitReconnection() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        try store.activate([.https])
        var moved = workspace
        moved.executable += "-new"
        let next = Store(workspace: moved)
        #expect(next.needsReconnect)
        try next.reconnect()
        #expect(!next.needsReconnect)
        #expect(moved.rulesMatch(next.config))
        #expect(!workspace.rulesMatch(next.config))
    }
}

/*
 * Project setup and per-repository access changes.
 */
@Test func configureProjectFromEmptyFolder() throws {
    try withWorkspace { workspace, _ in
        let git = workspace.git
        let folder = git.home.appending(path: "new project", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try git.initialize(folder)
        #expect(throws: GateError.self) { try git.initialize(folder) }
        let local = try #require(git.inspect(folder).first)
        #expect(local.remote == nil)
        #expect(throws: GateError.self) { try git.setRemote("https://user:pass@example.org/team/demo", for: local) }
        try git.setRemote("https://example.org/team/demo.git", for: local)
        let remote = try #require(git.inspect(folder).first)
        #expect(remote.remote == "origin")
        #expect(remote.target?.path == "example.org/team/demo")
        try git.setRemote("git@example.org:team/ssh.git", for: remote)
        let ssh = try #require(git.inspect(folder).first)
        #expect(ssh.target?.ssh == true)
        _ = try git.run(["config", "--global", "user.name", "Global"])
        _ = try git.run(["config", "--global", "user.email", "test@example.org"])
        let inherited = try #require(git.inspect(folder).first)
        try git.setAuthor(GitAuthor(name: "Author", email: "work@example.org"), for: inherited)
        let custom = try #require(git.inspect(folder).first)
        #expect(custom.localIdentity)
        try git.setAuthor(nil, for: custom)
        let restored = try #require(git.inspect(folder).first)
        #expect(!restored.localIdentity && restored.author == "Global")
        _ = try git.run(["commit", "--allow-empty", "-m", "Test"], in: folder)
        _ = try git.run(["branch", "release/app"], in: folder)
        _ = try git.run(["update-ref", "refs/remotes/origin/production", "HEAD"], in: folder)
        let branches = try git.branches(for: restored)
        #expect(branches.contains("release/app"))
        #expect(branches.contains("production"))
    }
}

@Test func assignTokenWithoutBroadeningDisplacedAccess() throws {
    let scope = try Scope("git.example.org/team")
    let shared = Credential(scope: scope, repositories: [], account: "shared")
    let web = Credential(scope: scope, repositories: ["web"], account: "personal")
    let work = Credential(scope: scope, repositories: ["web", "app"], account: "work")
    let target = try #require(Destination(remote: "https://git.example.org/team/web.git"))
    let api = try #require(Destination(remote: "https://git.example.org/team/api.git"))
    var config = Configuration(credentials: [shared, web, work])
    try config.assign(work.id, to: target)
    try config.validate()
    #expect(config.credential(for: target)?.id == work.id)
    #expect(config.credentials[1].assigned.isEmpty)
    #expect(config.credentials[1].key == web.key)
    try config.assign(shared.id, to: target)
    #expect(config.credential(for: target)?.id == shared.id)
    try config.assign(web.id, to: target)
    #expect(config.credential(for: target)?.id == web.id)
    #expect(config.credential(for: api)?.id == shared.id)
    #expect(throws: GateError.self) { try config.assign(web.id, to: api) }
    try config.validate()
}

@Test func scanningSkipsExcludedCheckoutsWithoutAddingTheirParent() throws {
    try withWorkspace { workspace, repo in
        let config = Configuration(folders: [workspace.git.home.path], excludedProjects: [repo.path])
        var git = workspace.git
        git.executable = "/usr/bin/false"
        let scan = git.scan(config)
        #expect(scan.rows.isEmpty)
        #expect(scan.failures == 0)
    }
}

@Test @MainActor func activationReusesProjectsAndManualRefreshFindsChanges() async throws {
    let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: home) }
    let git = Git(home: home, globalFile: home.appending(path: ".gitconfig"))
    let workspace = Workspace(directory: home.appending(path: "settings"), executable: "/tmp/example", git: git)
    let root = home.appending(path: "projects")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    try workspace.save(Configuration(integrations: [], folders: [root.path]))
    let store = Store(workspace: workspace)
    while store.scanning { await Task.yield() }
    #expect(store.repositories.first?.initialized == false)

    _ = try git.run(["init", "-q", root.appending(path: "repo").path])
    store.refresh(onActivation: true)
    #expect(!store.scanning)
    store.refresh()
    while store.scanning { await Task.yield() }
    #expect(store.repositories.map(\.name) == ["repo"])
}
