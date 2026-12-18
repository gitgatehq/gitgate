import Foundation

/* Git passes the destination on stdin. Never trust a URL, token or account
   supplied by a repository to select a different server or update Keychain. */
struct AccessRequest: Sendable {
    let target: Destination
    let username: String?
    let path: String

    init?(_ data: Data) {
        guard data.count <= 65536, !data.contains(0), !data.contains(13),
              let request = String(data: data, encoding: .utf8) else { return nil }
        var fields = [String: String]()
        for line in request.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.isEmpty { break }
            let pair = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { return nil }
            let name = String(pair[0])
            guard ["protocol", "host", "path", "username"].contains(name) else { continue }
            guard fields[name] == nil else { return nil }
            fields[name] = String(pair[1])
        }
        guard fields["protocol"] == "https", let host = fields["host"], let path = fields["path"],
              let target = Destination(host: host, path: path),
              fields["username"].map(Scope.validAccount) ?? true else { return nil }
        self.target = target
        self.path = path
        username = fields["username"]
    }

    func accepts(_ account: String) -> Bool { username == nil || username == account }

    func reusable(in config: Configuration) -> [Credential] {
        config.credentials.filter {
            $0.scope == target.scope && !$0.expired && accepts($0.account) && !$0.repositories.isEmpty
        }
    }
}

struct Activity: Codable, Equatable {
    var lastRequest: Date?
    var repositories: [String] = []
    var rejected: Set<String> = []
}

extension Workspace {
    func activity(_ id: UUID) -> Activity {
        (try? JSONDecoder().decode(Activity.self, from: Data(contentsOf: usage(id)))) ?? Activity()
    }

    func record(_ operation: String, for item: Credential, repo: String) throws {
        try locked {
            var entry = activity(item.id)
            switch operation {
            case "get":
                entry.lastRequest = .now
                entry.repositories.removeAll { $0 == repo }
                entry.repositories.insert(repo, at: 0)
                if entry.repositories.count > 250 {
                    entry.rejected.remove(entry.repositories.removeLast())
                }
            case "erase" where entry.repositories.contains(repo):
                entry.rejected.insert(repo)
            case "store" where entry.rejected.contains(repo):
                entry.rejected.remove(repo)
            default: return
            }
            try JSONEncoder().encode(entry).write(to: usage(item.id), options: .atomic)
        }
    }
}

/* A rejected token can still work for other repositories. Remember the rejection
   only for this path and let the next interactive request offer a replacement. */
@MainActor enum CredentialHelper {
    static func run(operation: String, workspace: Workspace) {
        let output = FileHandle.standardOutput
        do {
            var data = Data()
            while let chunk = try FileHandle.standardInput.read(upToCount: 8192), !chunk.isEmpty {
                data.append(chunk)
                if data.count > 65536 || data.suffix(2) == Data([10, 10]) { break }
            }
            guard let request = AccessRequest(data) else { throw GateError("Invalid Git request.") }
            let env = ProcessInfo.processInfo.environment
            let interactive = !["0", "false", "no", "off"].contains(env["GIT_TERMINAL_PROMPT"]?.lowercased() ?? "")
                && env["CI"] == nil && env["SSH_CONNECTION"] == nil
            let result = try handle(operation, request: request, workspace: workspace, interactive: interactive)
            try output.write(contentsOf: result)
        } catch {
            if operation == "get" {
                try? FileHandle.standardError.write(contentsOf: Data("GitGate: \(error.localizedDescription)\n".utf8))
                try? output.write(contentsOf: Data("quit=true\n\n".utf8))
            }
        }
    }

    static func handle(_ operation: String, request: AccessRequest, workspace: Workspace, interactive: Bool,
                       prompt: @MainActor (Workspace, AccessRequest, Credential?) throws -> Void = AccessWindow.show) throws -> Data {
        let target = request.target
        let config = try workspace.load()
        guard try workspace.git.isConnected(to: workspace.includeURL) else {
            throw GateError("GitGate is disconnected.")
        }
        let item = config.credential(for: target)
        if let item, !request.accepts(item.account) { throw GateError("The Git username differs from the saved account.") }
        guard operation == "get" else {
            if let item { try? workspace.record(operation, for: item, repo: target.repo) }
            return Data()
        }
        if let item, !item.expired, !workspace.activity(item.id).rejected.contains(target.repo) {
            do { return try response(item, request: request, workspace: workspace, interactive: interactive) }
            catch is Keychain.MissingItem { /* Offer a replacement only for a genuinely missing secret. */ }
        }
        guard interactive else { throw GateError("Open GitGate to configure this repository.") }
        try prompt(workspace, request, item)
        guard try workspace.git.isConnected(to: workspace.includeURL),
              let saved = try workspace.load().credential(for: target) else { throw GateError("GitGate disconnected.") }
        return try response(saved, request: request, workspace: workspace, interactive: interactive)
    }

    private static func response(_ item: Credential, request: AccessRequest, workspace: Workspace, interactive: Bool) throws -> Data {
        guard !item.expired, request.accepts(item.account), interactive || !item.biometric else {
            throw GateError("No matching access available.")
        }
        let secret = try Keychain.read(item)
        guard !secret.isEmpty, secret.allSatisfy({ (33...126).contains($0) }) else {
            throw GateError("Invalid Keychain item.")
        }
        var response = Data("username=\(item.account)\npassword=".utf8)
        response.append(secret)
        response.append(contentsOf: [10, 10])
        try? workspace.record("get", for: item, repo: request.target.repo)
        return response
    }
}
