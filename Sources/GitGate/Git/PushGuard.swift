import SwiftUI
import LocalAuthentication
import os

struct PushRule: Codable, Equatable, Sendable {
    enum Mode: String, Codable, CaseIterable {
        case allow = "Allow", ask = "Confirm", touch = "Touch ID"
    }
    var mode: Mode = .allow
    var branches: [String: Mode] = [:]
    var isProtected: Bool { mode != .allow || branches.values.contains { $0 != .allow } }
    var needsTouchID: Bool { mode == .touch || branches.values.contains(.touch) }

    // One decision covers the whole push. A branch override replaces the default for that ref.
    func approval(for updates: [PushUpdate]) -> Mode {
        var result = Mode.allow
        let prefix = "refs/heads/"
        for change in updates {
            let branch = change.ref.hasPrefix(prefix) ? String(change.ref.dropFirst(prefix.count)) : nil
            switch branch.flatMap({ branches[$0] }) ?? mode {
            case .touch: return .touch
            case .ask: result = .ask
            case .allow: continue
            }
        }
        return result
    }
}

/* Git supplies resolved object IDs and destination refs, including deletions.
   A single approval covers the entire update set in this invocation. */
struct PushUpdate: Equatable {
    let ref: String
    let before: String
    let after: String
    var deletion: Bool { after.allSatisfy { $0 == "0" } }
    var creation: Bool { before.allSatisfy { $0 == "0" } }

    static func parse(_ data: Data) throws -> [Self] {
        let invalid = GateError("Impossible de vérifier les modifications Git.")
        guard data.count <= 1024 * 1024, let raw = String(data: data, encoding: .utf8) else { throw invalid }
        if raw.isEmpty { return [] }
        let lines = raw.split(separator: "\n")
        guard !lines.isEmpty, lines.count <= 128 else { throw invalid }
        return try lines.map { line in
            let parts = line.split(separator: " ").map(String.init)
            guard parts.count == 4, parts[2].hasPrefix("refs/"),
                  parts[2].unicodeScalars.allSatisfy({ !$0.properties.isBidiControl && $0.value > 32 }),
                  parts[1].count == parts[3].count,
                  [parts[1], parts[3]].allSatisfy({ $0.wholeMatch(of: /[0-9a-f]{40}([0-9a-f]{24})?/) != nil })
            else { throw invalid }
            return Self(ref: parts[2], before: parts[3], after: parts[1])
        }
    }

    struct Summary {
        let ref: String
        let action: String
        let warning: Bool
        let range: String
        let details: String
        var stats: String = ""
        var commits: Int?
    }

    func summary(git: Git, directory: URL) -> Summary {
        if deletion { return Summary(ref: ref, action: "Suppression", warning: true, range: before, details: "") }
        let rewrite = !creation && (try? git.run(["merge-base", "--is-ancestor", before, after], in: directory)) == nil
        let title = creation ? "Création" : rewrite ? "Historique réécrit ou inconnu" : "Mise à jour"
        let range = creation ? after : before + ".." + after
        let log = try? git.run(["log", "--no-show-signature", "--no-color", "-10", "--format=%h  %s", range, "--"], in: directory)
        var summary = Summary(ref: ref, action: title, warning: rewrite, range: range,
                              details: log.map { String($0.prefix(1400)) } ?? "Historique indisponible")
        if !creation {
            let count = try? git.run(["rev-list", "--count", range, "--"], in: directory)
            summary.commits = count.flatMap { Int($0.trimmingCharacters(in: .newlines)) }
            let stats = try? git.run(["diff", "--no-ext-diff", "--no-textconv", "--shortstat", before, after, "--"], in: directory)
            summary.stats = stats?.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "files changed", with: "fichiers modifiés")
                .replacingOccurrences(of: "file changed", with: "fichier modifié")
                .replacingOccurrences(of: "deletion", with: "suppression") ?? ""
        }
        return summary
    }
}

/*
 * Each protected push requires a fresh local decision. Decline is the default.
 */
@MainActor enum PushGuard {
    static func run(_ args: [String], workspace: Workspace, input: FileHandle = .standardInput,
                    approve: @MainActor (String, PushRule.Mode, [PushUpdate], Git) throws -> Void = prompt) -> Int32 {
        do {
            guard args.count == 4 else {
                throw GateError("Appel GitGate invalide. Vérifiez les hooks de ce dépôt.")
            }
            // The HTTPS transport approves the actual outgoing packet once.
            guard !args[3].hasPrefix("gitgate://"), let target = Destination(remote: args[3]) else { return 0 }
            let path = target.path
            let config = try workspace.load()
            guard config.includes(.push), let rule = config.pushRules[path],
                  let data = try input.readToEnd() else { return 0 }
            let updates = try PushUpdate.parse(data)
            let mode = rule.approval(for: updates)
            guard mode != .allow else { return 0 }
            try approve(path, mode, updates, workspace.git)
            return 0
        } catch {
            FileHandle.standardError.write(Data("GitGate: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    static func prompt(_ path: String, _ mode: PushRule.Mode, _ updates: [PushUpdate], _ git: Git) throws {
        let env = ProcessInfo.processInfo.environment
        guard env["SSH_CONNECTION"] == nil, env["CI"] == nil else { throw GateError("Approbation locale requise.") }
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let changes = updates.map { $0.summary(git: git, directory: directory) }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let view = PushReview(path: path, directory: directory, changes: changes, mode: mode)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "GitGate"
        window.styleMask = [.titled]
        window.center()
        app.activate()
        let timer = Timer(timeInterval: 120, repeats: false) { _ in
            MainActor.assumeIsolated { NSApp.abortModal() }
        }
        RunLoop.main.add(timer, forMode: .modalPanel)
        let decision = app.runModal(for: window)
        timer.invalidate()
        window.orderOut(nil)
        guard decision == .OK else { throw GateError("Push refusé.") }
        if mode == .touch {
            try authenticate("Autoriser le push vers \(path)")
        }
    }

    nonisolated static func authenticate(_ reason: String) throws {
        let context = LAContext()
        context.localizedFallbackTitle = ""
        let result = DispatchSemaphore(value: 0)
        let approved = OSAllocatedUnfairLock(initialState: false)
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            throw GateError("Touch ID indisponible.")
        }
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { ok, _ in
            approved.withLock { $0 = ok }
            result.signal()
        }
        guard result.wait(timeout: .now() + 30) == .success, approved.withLock({ $0 }) else { throw GateError("Authentification refusée.") }
    }
}
