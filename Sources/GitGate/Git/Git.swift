import Foundation

struct Git: Sendable {
    var home = FileManager.default.homeDirectoryForCurrentUser
    var globalFile: URL?

    // Run Git directly. Never evaluate repository paths or config values as shell commands.
    func run(_ arguments: [String], in directory: URL? = nil, optional: Bool = false) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        task.arguments = arguments
        task.currentDirectoryURL = directory ?? home
        var environment = ["HOME": home.path, "PATH": "/usr/bin:/bin", "GIT_TERMINAL_PROMPT": "0"]
        if let globalFile {
            environment["GIT_CONFIG_GLOBAL"] = globalFile.path
            environment["GIT_CONFIG_NOSYSTEM"] = "1"
        }
        task.environment = environment
        let output = Pipe()
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        if optional && task.terminationStatus == 1 { return "" }
        guard task.terminationStatus == 0 else {
            throw GateError("Git could not read or update the configuration. Check Git and file permissions.")
        }
        return String(decoding: data, as: UTF8.self)
    }

    func isConnected(to file: URL) throws -> Bool {
        let includes = try run(["config", "--global", "--no-includes", "--null", "--get-all", "include.path"],
                               optional: true)
        return includes.split(separator: "\0").contains(Substring(file.path))
    }

    func globalAuthor() throws -> GitAuthor {
        func read(_ key: String) throws -> String {
            try run(["config", "--global", "--no-includes", "--get", key], optional: true)
                .trimmingCharacters(in: .newlines)
        }
        return try GitAuthor(name: read("user.name"), email: read("user.email"))
    }

    func connect(_ enabled: Bool, to file: URL) throws {
        guard try isConnected(to: file) != enabled else { return }
        if enabled {
            try updateGlobal(include: file)
        } else {
            _ = try run(["config", "--global", "--no-includes", "--fixed-value", "--unset-all", "include.path", file.path])
        }
    }

    /* Stage both fields with Git's config writer under the normal Git lock. Keep our include
       last so an initially empty global config cannot override organization profiles later. */
    func updateGlobal(author: GitAuthor? = nil, replacing expected: GitAuthor? = nil, include file: URL) throws {
        try author?.validate()
        let standard = home.appending(path: ".gitconfig")
        let xdg = home.appending(path: ".config/git/config")
        let manager = FileManager.default
        let useXDG = !manager.fileExists(atPath: standard.path) && manager.fileExists(atPath: xdg.path)
        let url = (globalFile ?? (useXDG ? xdg : standard)).resolvingSymlinksInPath()
        let lock = url.appendingPathExtension("lock")
        let fd = open(lock.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd != -1 else {
            throw GateError("Git configuration is busy or read-only. Try again.")
        }
        close(fd)
        var saved = false
        defer { if !saved { try? manager.removeItem(at: lock) } }
        if manager.fileExists(atPath: url.path) {
            try Data(contentsOf: url).write(to: lock)
        }
        if let expected, try globalAuthor() != expected {
            throw GateError("Your Git identity changed. Refresh before editing it.")
        }
        let connected = try isConnected(to: file)
        let base = ["config", "--file", lock.path, "--no-includes"]
        if let author {
            _ = try run(base + ["user.name", author.name])
            _ = try run(base + ["user.email", author.email])
        }
        if connected {
            _ = try run(base + ["--fixed-value", "--unset-all", "include.path", file.path])
        }
        if connected || author == nil {
            let handle = try FileHandle(forWritingTo: lock)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data("\n[include]\n\tpath = \(quoted(file.path))\n".utf8))
        }
        saved = rename(lock.path, url.path) == 0
        guard saved else { throw GateError("Could not save your Git configuration.") }
    }
}

private func quoted(_ value: String) -> String {
    "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"") + "\""
}

/* One shared configuration for the desktop app and Git's short-lived helper processes. */
struct Workspace: Sendable {
    var directory: URL
    var executable: String
    var git = Git()

    static var local: Workspace {
        let support = URL.applicationSupportDirectory.appending(path: "GitGate", directoryHint: .isDirectory)
        return Workspace(directory: support, executable: Bundle.main.executableURL!.path)
    }

    var configURL: URL { directory.appending(path: "configuration.json") }
    var includeURL: URL { directory.appending(path: "gitconfig") }
    func usage(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".used") }

    func load() throws -> Configuration {
        guard FileManager.default.fileExists(atPath: configURL.path) else { return Configuration() }
        let config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configURL))
        try config.validate()
        return config
    }

    func save(_ config: Configuration, replacing expected: Configuration? = nil, reconnect: Bool = false) throws {
        try config.validate()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try locked { try persist(config, replacing: expected, reconnect: reconnect) }
    }

    func locked(_ work: () throws -> Void) throws {
        let fd = open(directory.appending(path: "settings.lock").path, O_CREAT | O_RDWR, 0o600)
        guard fd != -1 else { throw GateError("Cannot lock GitGate settings.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw GateError("GitGate settings are busy.") }
        try work()
    }

    private func persist(_ config: Configuration, replacing expected: Configuration?, reconnect: Bool) throws {
        let old = try load()
        guard expected == nil || expected == old else {
            throw GateError("Settings changed. Refresh and try again.")
        }
        let data = try JSONEncoder().encode(config)
        do {
            if reconnect || expected == nil || old.identities != config.identities {
                try writeRules(config)
            }
            try data.write(to: configURL, options: .atomic)
        } catch {
            try writeRules(old)
            throw error
        }
        let current = Set(config.identities.map(\.id))
        for item in old.identities where !current.contains(item.id) {
            try? FileManager.default.removeItem(at: identityURL(item.id))
        }
    }

    private func identityURL(_ id: UUID) -> URL { directory.appending(path: "\(id).gitconfig") }

    private func writeRules(_ config: Configuration) throws {
        guard [executable, directory.path].allSatisfy({
            $0.hasPrefix("/") && $0.rangeOfCharacter(from: .controlCharacters) == nil
        }) else { throw GateError("Move GitGate to a standard application folder.") }
        var rules = "# Managed by GitGate\n"
        for profile in config.identities {
            let file = identityURL(profile.id)
            let user = "[user]\n\tname = \(quoted(profile.author))\n\temail = \(quoted(profile.email))\n"
            try user.write(to: file, atomically: true, encoding: .utf8)
            for scope in profile.scopes {
                let origins = ["https://\(scope.path)", "https://*@\(scope.path)", "ssh://git@\(scope.path)"]
                if !scope.host.contains(":") {
                    let path = scope.owner.isEmpty ? "*" : scope.owner + "/*"
                    rules += "[includeIf \"hasconfig:remote.*.url:git@\(scope.host):\(path)\"]\n\tpath = \(quoted(file.path))\n"
                }
                for prefix in origins {
                    rules += "[includeIf \"hasconfig:remote.*.url:\(prefix)/*\"]\n\tpath = \(quoted(file.path))\n"
                }
            }
        }
        let shellPath = executable.replacingOccurrences(of: "'", with: "'\\''")
        let command = quoted("!'\(shellPath)' --credential-helper")
        // Match the protocol only. Git supplies the host and full path on every request.
        rules += "[credential \"https://\"]\n\tuseHttpPath = true\n\thelper =\n\thelper = \(command)\n"
        try rules.write(to: includeURL, atomically: true, encoding: .utf8)
    }
}
