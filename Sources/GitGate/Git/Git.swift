import Foundation

struct Git: Sendable {
    var home = FileManager.default.homeDirectoryForCurrentUser
    var globalFile: URL?
    // Finder launches apps without Homebrew on PATH.
    var executable = ["/opt/homebrew/bin/git", "/usr/local/bin/git"].first {
        FileManager.default.isExecutableFile(atPath: $0)
    } ?? "/usr/bin/git"

    var version: String? {
        guard let match = try? run(["--version"]).firstMatch(of: /^git version ([0-9]+\.[0-9]+\.[0-9]+)(?:\s|$)/)
        else { return nil }
        return String(match.1)
    }

    // Run Git directly. Never evaluate repository paths or config values as shell commands.
    func run(_ arguments: [String], in directory: URL? = nil, optional: Bool = false) throws -> String {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: executable)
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
        let exited = DispatchSemaphore(value: 0)
        task.terminationHandler = { _ in exited.signal() }
        try task.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        if optional && task.terminationStatus == 1 { return "" }
        guard task.terminationStatus == 0 else {
            throw GateError("Git n’a pas pu lire ou modifier la configuration. Vérifiez les permissions des fichiers.")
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
            throw GateError("Configuration Git occupée ou en lecture seule. Réessayez.")
        }
        close(fd)
        var saved = false
        defer { if !saved { try? manager.removeItem(at: lock) } }
        if manager.fileExists(atPath: url.path) {
            try Data(contentsOf: url).write(to: lock)
        }
        if let expected, try globalAuthor() != expected {
            throw GateError("Votre identité Git a changé. Actualisez avant de la modifier.")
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
            try handle.write(contentsOf: Data("\n[include]\n\tpath = \(gitConfigValue(file.path))\n".utf8))
        }
        saved = rename(lock.path, url.path) == 0
        guard saved else { throw GateError("Impossible d’enregistrer la configuration Git.") }
    }
}

func gitConfigValue(_ value: String) -> String {
    "\"" + value.replacingOccurrences(of: "\\", with: "\\\\")
        .replacingOccurrences(of: "\"", with: "\\\"") + "\""
}
