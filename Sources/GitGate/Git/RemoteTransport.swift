import Foundation

/* Git handles refspecs, negotiation and pack generation. Only this process
   contacts the HTTPS server. No secret goes to Git, its hooks or its children. */
@MainActor enum RemoteTransport {
    static func run(_ remote: String, workspace: Workspace) throws {
        let request = try AccessRequest(remote: remote)
        let env = ProcessInfo.processInfo.environment
        let interactive = !["0", "false", "no", "off"].contains(env["GIT_TERMINAL_PROMPT"]?.lowercased() ?? "")
            && env["CI"] == nil && env["SSH_CONNECTION"] == nil
        var options: [String: String] = [:]
        var advertisement = Data()
        var push = false
        var access: HTTPSAccess?
        while let line = readLine(), !line.isEmpty {
            switch line {
            case "capabilities":
                print("fetch\npush\noption\n")
            case "list", "list for-push":
                push = line == "list for-push"
                let result = try discover(request, workspace: workspace, push: push, interactive: interactive)
                access = result.0
                advertisement = result.1
                for ref in try GitPackets.refs(advertisement) { print(ref) }
                print()
            case let line where line.hasPrefix("option "):
                let parts = line.split(separator: " ", maxSplits: 2)
                guard parts.count == 3 else { throw GitPackets.invalid }
                let key = String(parts[1])
                if ["progress", "verbosity", "dry-run", "atomic", "followtags", "depth", "cloning", "update-shallow", "cas"].contains(key) {
                    options[key == "cas" ? "cas:" + parts[2] : key] = String(parts[2])
                    print("ok")
                } else { print("unsupported") }
            default:
                let prefix = push ? "push " : "fetch "
                guard let access, line.hasPrefix(prefix) else { throw GitPackets.invalid }
                var lines = [String(line.dropFirst(prefix.count))]
                while let more = readLine(), !more.isEmpty {
                    guard more.hasPrefix(prefix) else { throw GitPackets.invalid }
                    lines.append(String(more.dropFirst(prefix.count)))
                }
                let result = try exchange(push: push, lines: lines, options: options, advertisement: advertisement,
                                          git: workspace.git, post: access.post)
                try FileHandle.standardOutput.write(contentsOf: result)
                print()
            }
            fflush(stdout)
        }
    }

    /*
     * Only discovery can retry. Keep the selected access for the entire
     * exchange so neither a pack upload nor a push is ever replayed.
     */
    static func discover(_ request: AccessRequest, workspace: Workspace, push: Bool, interactive: Bool,
                         probe: (HTTPSAccess) throws -> Data = { try $0.discover() },
                         prompt: @MainActor (Workspace, AccessRequest, Credential?) throws -> Void = AccessWindow.show) throws -> (HTTPSAccess, Data) {
        let target = request.target
        let config = try workspace.load()
        guard config.includes(.https), try workspace.git.isConnected(to: workspace.includeURL) else {
            throw GateError("GitGate est déconnecté.")
        }
        let current = config.credential(for: target)

        func attempt(_ item: Credential?) throws -> (HTTPSAccess, Data)? {
            let server = HTTPSAccess(workspace: workspace, item: item, target: target, push: push)
            do {
                let refs = try probe(server)
                if item == nil { try? workspace.recordPublicRead(target, allowed: true) }
                return (server, refs)
            } catch is Keychain.MissingItem {
                return nil
            } catch is Workspace.OAuthExpired, is HTTPSAccess.AuthenticationRequired {
                if let item { try? workspace.record(.rejected, for: item, repo: target.repo) }
                else { try? workspace.recordPublicRead(target, allowed: false) }
                return nil
            }
        }

        if let current, !request.accepts(current.account) {
            throw GateError("L’identifiant Git diffère du compte enregistré.")
        }
        if let current, !current.expired, !workspace.activity(current.id).rejected.contains(target.repo),
           let result = try attempt(current) { return result }
        if !push, current != nil || config.managedHosts.contains(target.scope.host),
           let result = try attempt(nil) { return result }

        guard interactive else { throw GateError("Ouvrez GitGate pour configurer ce dépôt.") }
        try prompt(workspace, request, current)
        let updated = try workspace.load()
        guard updated.includes(.https), try workspace.git.isConnected(to: workspace.includeURL),
              let saved = updated.credential(for: target) else { throw GateError("GitGate déconnecté.") }
        guard !saved.expired, request.accepts(saved.account) else { throw GateError("Accès refusé.") }
        guard let result = try attempt(saved) else { throw HTTPSAccess.AuthenticationRequired() }
        return result
    }

    /* send-pack and fetch-pack exchange one or more framed requests, followed
       by a flush and plain helper status lines. No shell is involved. */
    static func exchange(push: Bool, lines: [String], options: [String: String], advertisement: Data,
                         git: Git, directory: URL? = nil, post: (Data) throws -> Data) throws -> Data {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: git.executable)
        child.currentDirectoryURL = directory
        var args = push ? ["send-pack", "--stateless-rpc", "--helper-status"] : ["fetch-pack", "--stateless-rpc", "--lock-pack"]
        if options["progress"] == "false" { args.append("--no-progress") }
        if push {
            for key in ["dry-run", "atomic"] where options[key] == "true" { args.append("--" + key) }
            for (key, value) in options where key.hasPrefix("cas:") { args.append("--force-with-lease=" + value) }
        } else {
            if options["followtags"] == "true" { args.append("--include-tag") }
            if options["cloning"] == "true" { args.append("--cloning") }
            if options["update-shallow"] == "true" { args.append("--update-shallow") }
            if let depth = options["depth"], UInt(depth) != nil { args.append("--depth=" + depth) }
        }
        child.arguments = args + ["--stdin", "gitgate"]
        let input = Pipe(), output = Pipe()
        child.standardInput = input
        child.standardOutput = output
        let writer = input.fileHandleForWriting, reader = output.fileHandleForReading
        var preamble = Data()
        for line in lines { preamble.append(try GitPackets.packet(line + "\n")) }
        preamble.append(GitPackets.flush)
        preamble.append(advertisement)
        try child.run()
        defer {
            try? writer.close()
            try? reader.close()
            if child.isRunning { child.terminate() }
        }
        try writer.write(contentsOf: preamble)
        var sent = false
        while true {
            var body = Data()
            while true {
                let n = try GitPackets.size(reader.readData(ofLength: 4))
                if n == 0 { break }
                let bytes = reader.readData(ofLength: n - 4)
                guard bytes.count == n - 4 else { throw GitPackets.invalid }
                guard body.count + bytes.count <= 256 * 1024 * 1024 else {
                    throw GateError("Envoi trop volumineux pour GitGate (256 Mio maximum par requête).")
                }
                body.append(bytes)
            }
            if body.isEmpty { break }
            guard !push || (!sent && options["dry-run"] != "true") else { throw GitPackets.invalid }
            sent = true
            try writer.write(contentsOf: post(body))
        }
        try writer.close()
        let status = reader.readDataToEndOfFile()
        child.waitUntilExit()
        guard child.terminationStatus == 0 || (push && !status.isEmpty) else { throw GitPackets.invalid }
        return status
    }
}
