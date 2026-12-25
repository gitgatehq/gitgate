import Foundation
import Testing
@testable import GitGate

@Test func pushFiltersUseDestinationAndHandleDelete() throws {
    let zero = String(repeating: "0", count: 40)
    let sha = String(repeating: "b", count: 40)
    let data = Data("HEAD \(sha) refs/heads/staging \(zero)\n(delete) \(zero) refs/heads/production \(sha)\n".utf8)
    let updates = try PushUpdate.parse(data)
    #expect(updates.count == 2)
    #expect(updates[0].creation)
    #expect(updates[1].deletion)
    let rules = PushRule(mode: .ask, branches: ["staging": .allow, "production": .touch])
    #expect(rules.approval(for: updates) == .touch)
    #expect(rules.approval(for: updates.reversed()) == .touch)
    #expect(rules.approval(for: [updates[0]]) == .allow)
    #expect(PushRule(branches: ["prod": .ask]).approval(for: updates) == .allow)
    #expect(PushRule(mode: .ask).approval(for: updates) == .ask)
    #expect(PushRule(mode: .ask).approval(for: []) == .allow)
    let tag = PushUpdate(ref: "refs/tags/production", before: zero, after: sha)
    #expect(rules.approval(for: [tag]) == .ask)
    #expect(throws: GateError.self) { try PushUpdate.parse(Data("HEAD abc refs/heads/prod 0".utf8)) }
}

/* Exercise the native event with real Git and a local bare remote. */
@Test func configuredHookCoexistsWithTheRepositoryHook() throws {
    try withWorkspace { workspace, repo in
        let git = workspace.git
        let app = URL(fileURLWithPath: workspace.executable)
        let custom = repo.appending(path: "custom-hooks")
        let existing = custom.appending(path: "pre-push")
        try FileManager.default.createDirectory(at: custom, withIntermediateDirectories: false)
        let script = "#!/bin/sh\ncat > \"$HOME/local.input\"\n"
        try script.write(to: existing, atomically: true, encoding: .utf8)
        try "#!/bin/sh\nprintf '%s\\n' \"$@\" > \"$HOME/args\"\ncat > \"$HOME/gate.input\"\n"
            .write(to: app, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: app.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: existing.path)
        _ = try git.run(["config", "core.hooksPath", custom.path], in: repo)
        let remote = git.home.appending(path: "upstream.git")
        _ = try git.run(["init", "--bare", "-q", remote.path])
        _ = try git.run(["remote", "add", "origin", remote.path], in: repo)
        _ = try git.run(["-c", "user.name=Test", "-c", "user.email=test@example.org",
                         "commit", "-q", "--allow-empty", "-m", "Test"], in: repo)
        let local = repo.appending(path: ".git/config")
        let before = try Data(contentsOf: local)
        let empty = Configuration()
        try workspace.save(empty)
        try git.connect(true, to: workspace.includeURL)
        func events() throws -> String {
            try git.run(["config", "--get-all", "hook.gitgate.event"], in: repo, optional: true)
        }
        #expect(try events().isEmpty)
        let protected = Configuration(pushRules: ["example.org/team/project": PushRule(mode: .ask)])
        try workspace.save(protected, replacing: empty)
        #expect(try workspace.load() == protected)
        #expect(try events() == "pre-push\n")
        #expect(try git.run(["hook", "list", "pre-push"], in: repo).contains("gitgate"))
        _ = try git.run(["push", "origin", "HEAD:refs/heads/main"], in: repo)
        let args = try String(contentsOf: git.home.appending(path: "args"), encoding: .utf8)
        #expect(args == "--pre-push\norigin\n\(remote.path)\n")
        let input = try Data(contentsOf: git.home.appending(path: "gate.input"))
        #expect(try PushUpdate.parse(input).first?.ref == "refs/heads/main")
        #expect(try Data(contentsOf: git.home.appending(path: "local.input")) == input)
        #expect(try String(contentsOf: existing, encoding: .utf8) == script)
        #expect(!FileManager.default.fileExists(atPath: repo.appending(path: ".git/hooks/pre-push").path))
        #expect(try Data(contentsOf: local) == before)
        try git.connect(false, to: workspace.includeURL)
        #expect(try events().isEmpty)
        try git.connect(true, to: workspace.includeURL)
        #expect(try events() == "pre-push\n")
        try workspace.save(empty, replacing: protected)
        #expect(try events().isEmpty)
        #expect(try git.run(["config", "--get", "credential.https://.helper"], in: repo, optional: true).isEmpty)
    }
}

@MainActor @Test func installedGitIsCheckedOnRefreshAndEnable() throws {
    try withWorkspace { workspace, _ in
        var stub = workspace
        stub.git.executable = workspace.executable
        func report(_ version: String) throws {
            try "#!/bin/sh\nif [ \"$1\" = --version ]; then echo 'git version \(version)'; else exec /usr/bin/git \"$@\"; fi\n"
                .write(toFile: workspace.executable, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: workspace.executable)
        }
        try report("2.54.0")
        let store = Store(workspace: stub)
        #expect(store.gitReady)
        try report("2.53.9 (Apple Git)")
        #expect(throws: GateError.self) { try store.activate([.https]) }
        #expect(store.gitVersion == "2.53.9")
        #expect(!store.connected && !store.gitReady)
        #expect(try !workspace.git.isConnected(to: workspace.includeURL))
        try report("unknown")
        store.refresh()
        #expect(!store.gitReady)
        try report("2.56.1")
        try store.activate([.https])
        #expect(store.gitReady && store.connected)
    }
}

@MainActor @Test func pushRulesCanBeAddedPausedAndRemoved() throws {
    try withWorkspace { workspace, _ in
        let target = try #require(Destination(remote: "https://example.org/team/project"))
        let rule = PushRule(branches: ["main": .ask])
        let store = Store(workspace: workspace)
        try store.activate([.push])
        #expect(store.integrations == [.push])
        try store.setPushRule(rule, for: target)
        #expect(try workspace.load().pushRules[target.path] == rule)
        #expect(try String(contentsOf: workspace.includeURL, encoding: .utf8).contains("pre-push"))
        try store.activate([.https])
        #expect(try !String(contentsOf: workspace.includeURL, encoding: .utf8).contains("pre-push"))
        #expect(throws: GateError.self) { try store.setPushRule(PushRule(mode: .ask), for: target) }
        #expect(try workspace.load().pushRules[target.path] == rule)
        try store.setPushRule(PushRule(), for: target)
        #expect(try !workspace.load().hasPushRules)
    }
}

@MainActor @Test func protectedPushRequiresANewDecisionEachTime() throws {
    try withWorkspace { workspace, _ in
        let rule = PushRule(branches: ["production": .touch])
        try workspace.save(Configuration(pushRules: ["example.org/team/project": rule]))
        let zero = String(repeating: "0", count: 40)
        let sha = String(repeating: "d", count: 40)
        var prompts = 0
        @MainActor func perform(_ branch: String, remote: String = "https://example.org/team/project.git",
                                approve: Bool) throws -> Int32 {
            let args = ["GitGate", "--pre-push", "origin", remote]
            let pipe = Pipe()
            try pipe.fileHandleForWriting.write(contentsOf: Data("HEAD \(sha) refs/heads/\(branch) \(zero)\n".utf8))
            try pipe.fileHandleForWriting.close()
            return PushGuard.run(args, workspace: workspace, input: pipe.fileHandleForReading) { path, mode, changes, _ in
                #expect(path == "example.org/team/project")
                #expect(mode == .touch)
                #expect(changes.first?.after == sha)
                prompts += 1
                if !approve { throw GateError("Denied by test") }
            }
        }
        #expect(try perform("production", remote: "https://example.org/team/other.git", approve: false) == 0)
        #expect(try perform("production", remote: "/tmp/example.git", approve: false) == 0)
        #expect(try perform("dev", approve: false) == 0)
        #expect(prompts == 0)
        #expect(try perform("production", approve: false) == 1)
        #expect(try perform("production", remote: "git@example.org:team/project.git", approve: true) == 0)
        #expect(try perform("production", approve: false) == 1)
        #expect(prompts == 3)
    }
}

@MainActor @Test func activateFromProjectValidatesBeforeChangingGit() throws {
    try withWorkspace { workspace, _ in
        let store = Store(workspace: workspace)
        let target = try #require(Destination(remote: "https://example.org/team/project"))
        #expect(throws: GateError.self) {
            try store.setPushRule(PushRule(branches: ["bad branch": .ask]), for: target, activating: true)
        }
        #expect(!store.connected)
        let rule = PushRule(branches: ["production": .ask])
        try store.setPushRule(rule, for: target, activating: true)
        #expect(store.pushActive)
        #expect(store.integrations == [.push])
        #expect(try workspace.load().pushRules[target.path] == rule)
        var moved = workspace
        moved.executable += "-new"
        let reopened = Store(workspace: moved)
        #expect(reopened.needsReconnect)
        let next = PushRule(mode: .ask)
        try reopened.setPushRule(next, for: target, activating: true)
        #expect(reopened.pushActive)
        #expect(moved.rulesMatch(try moved.load()))
    }
}
