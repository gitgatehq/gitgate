import Foundation
import Testing
@testable import GitGate

@Test func transportPreservesAccountAndExactPath() throws {
    let request = try AccessRequest(remote: "gitgate://alex@example.org/team/web")
    #expect(request.path == "team/web")
    #expect(request.accepts("alex"))
    #expect(!request.accepts("another"))
    #expect(throws: GateError.self) { try AccessRequest(remote: "gitgate://alex:pass@example.org/team/web") }
    #expect(throws: GateError.self) { try AccessRequest(remote: "https://example.org/team/web") }
}

@MainActor @Test func rejectUnverifiedPolicyAndMalformedWrites() throws {
    let target = try #require(Destination(remote: "gitgate://example.org:443/team/project.git"))
    let path = "example.org/team/Project"
    var config = Configuration(pushRules: [path: PushRule(branches: ["production": .touch])])
    let trusted = Keychain.Policy(config)
    let change = String(repeating: "a", count: 40) + " " + String(repeating: "0", count: 40)
    let packet = try GitPackets.packet(change + " refs/heads/production\0 report-status")
    var prompts = 0
    @MainActor func attempt(_ body: Data, _ policy: Keychain.Policy?) throws {
        try HTTPSAccess.review(body, target: target, config: config, trusted: policy, git: Git()) { _, mode, updates, _ in
            #expect(mode == .touch && updates.first?.deletion == true)
            prompts += 1
            throw GateError("Refus")
        }
    }
    let valid = packet + GitPackets.flush
    for bad in [Data(), packet, packet + packet + GitPackets.flush, GitPackets.flush, valid + packet] {
        #expect(throws: GateError.self) { try attempt(bad, trusted) }
    }
    #expect(throws: GateError.self) { try attempt(valid, nil) }
    #expect(prompts == 0)
    for _ in 0..<2 { #expect(throws: GateError.self) { try attempt(valid, trusted) } }
    config.pushRules = [:]
    #expect(throws: GateError.self) { try attempt(valid, trusted) }
    #expect(prompts == 2)
}

/* Exercise the same packets as Smart HTTP against a disposable Git server.
   Only the network and biometric callback are replaced. */
@MainActor @Test func realPackExchangeAndApproval() throws {
    try withWorkspace { workspace, source in
        let git = workspace.git
        let server = git.home.appending(path: "server")
        let clone = git.home.appending(path: "clone")
        _ = try git.run(["init", "--bare", "-q", server.path])
        _ = try git.run(["init", "-q", clone.path])
        _ = try git.run(["-c", "user.name=Test", "-c", "user.email=t@example.org", "commit", "-qm", "test", "--allow-empty"], in: source)
        let oid = try git.run(["rev-parse", "HEAD"], in: source).trimmingCharacters(in: .newlines)
        let target = try #require(Destination(remote: "gitgate://host/team/demo.git"))
        let config = Configuration(pushRules: [target.path: PushRule(branches: ["production": .touch, "release": .touch])])
        func rpc(_ push: Bool, _ body: Data? = nil) throws -> Data {
            let process = Process(), input = Pipe(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: git.executable)
            process.arguments = [push ? "receive-pack" : "upload-pack", "--stateless-rpc"]
                + (body == nil ? ["--advertise-refs"] : []) + [server.path]
            process.environment = ["HOME": git.home.path, "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
            process.standardInput = input
            process.standardOutput = output
            try process.run()
            if let body { try input.fileHandleForWriting.write(contentsOf: body) }
            try input.fileHandleForWriting.close()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            return data
        }
        let branches = ["production", "release"]
        var approvals = 0
        let result = try RemoteTransport.exchange(push: true, lines: branches.map { "HEAD:refs/heads/" + $0 },
            options: [:], advertisement: rpc(true), git: git, directory: source) { body in
            try HTTPSAccess.review(body, target: target, config: config, trusted: Keychain.Policy(config), git: git) { _, mode, updates, _ in
                approvals += 1
                #expect(mode == .touch)
                #expect(updates.count == 2 && updates.allSatisfy { $0.after == oid })
            }
            return try rpc(true, body)
        }
        #expect(approvals == 1)
        #expect(String(decoding: result, as: UTF8.self).contains("ok refs/heads/production"))
        let refs = try rpc(false)
        #expect(try GitPackets.refs(refs).contains(oid + " refs/heads/production"))
        _ = try RemoteTransport.exchange(push: false, lines: [oid + " refs/heads/production"],
            options: [:], advertisement: refs, git: git, directory: clone) { try rpc(false, $0) }
        #expect(try git.run(["cat-file", "-t", oid], in: clone) == "commit\n")
    }
}

/*
 * Public access is learned from Git, independently of credential health.
 */
@MainActor @Test func readFallsBackBeforeLogin() throws {
    try withWorkspace { workspace, repo in
        let request = try AccessRequest(remote: "gitgate://forge.example.org/team/web.git")
        let target = request.target
        let item = Credential(scope: target.scope, repositories: [], account: "test")
        try workspace.save(Configuration(credentials: [item]))
        try workspace.git.connect(true, to: workspace.includeURL)
        let row = Repository(directory: repo, remote: "origin", target: target, author: "", email: "")
        var attempts: [Credential?] = []
        var prompts = 0
        @MainActor func read(rejectToken: Bool, isPublic: Bool) throws -> HTTPSAccess {
            try RemoteTransport.discover(request, workspace: workspace, push: false, interactive: true) { access in
                attempts.append(access.item)
                if access.item == nil ? !isPublic : rejectToken { throw HTTPSAccess.AuthenticationRequired() }
                return Data()
            } prompt: { _, _, previous in
                #expect(previous == item)
                prompts += 1
                throw GateError("Cancelled")
            }.0
        }

        #expect(try read(rejectToken: false, isPublic: true).item == item)
        #expect(attempts == [item])
        #expect(workspace.publicReads.isEmpty)
        attempts.removeAll()
        #expect(try read(rejectToken: true, isPublic: true).item == nil)
        #expect(attempts == [item, nil])
        #expect(workspace.activity(item.id).rejected == ["web"])
        let store = Store(workspace: workspace, helper: true)
        #expect(store.status(for: row) == .publicRead)
        #expect(throws: GateError.self) { try pushCredential(request, workspace: workspace, interactive: false) }
        #expect(prompts == 0)

        attempts.removeAll()
        #expect(throws: GateError.self) { try read(rejectToken: true, isPublic: false) }
        #expect(attempts == [nil])
        #expect(prompts == 1)
        store.refresh()
        #expect(store.status(for: row) == .rejected)
    }
}

@MainActor @Test func expiredTokenAndMissingAccountAllowPublicReads() throws {
    try withWorkspace { workspace, repo in
        let request = try AccessRequest(remote: "gitgate://github.com/team/web.git")
        let target = request.target
        let row = Repository(directory: repo, remote: "origin", target: target, author: "", email: "")
        let expired = Credential(scope: target.scope, repositories: ["web"], account: "test", expiry: .distantPast)
        try workspace.save(Configuration())
        try workspace.git.connect(true, to: workspace.includeURL)
        let store = Store(workspace: workspace, helper: true)
        #expect(store.status(for: row) == .noAccount)
        #expect(!store.status(for: row).warning)
        for credentials in [[], [expired]] {
            try store.commit(Configuration(credentials: credentials))
            let (access, _) = try RemoteTransport.discover(request, workspace: workspace, push: false, interactive: false) { access in
                #expect(access.item == nil)
                return Data()
            }
            #expect(access.item == nil)
            store.refresh()
            #expect(store.status(for: row) == .publicRead)
            #expect(workspace.publicReads == [target.path])
        }
    }
}

@MainActor @Test func onlyCredentialFailuresRetryAnonymously() throws {
    try withWorkspace { workspace, _ in
        let request = try AccessRequest(remote: "gitgate://github.com/team/web.git")
        let item = Credential(scope: request.target.scope, repositories: [], account: "test")
        try workspace.save(Configuration(credentials: [item]))
        try workspace.git.connect(true, to: workspace.includeURL)
        var attempts: [Credential?] = []
        @MainActor func read(_ failure: Error) throws {
            attempts.removeAll()
            _ = try RemoteTransport.discover(request, workspace: workspace, push: false, interactive: true) { access in
                attempts.append(access.item)
                if access.item != nil { throw failure }
                return Data()
            } prompt: { _, _, _ in
                Issue.record("Unexpected login")
            }
        }
        #expect(throws: URLError.self) { try read(URLError(.timedOut)) }
        #expect(attempts == [item])
        try read(Keychain.MissingItem())
        #expect(attempts == [item, nil])
        try read(Workspace.OAuthExpired())
        #expect(attempts == [item, nil])
        #expect(workspace.activity(item.id).rejected == ["web"])
    }
}
