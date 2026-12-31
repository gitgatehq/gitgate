import Foundation

/* One shared configuration for the desktop app and Git's short-lived helper processes. */
struct Workspace: Sendable {
    var directory: URL
    var executable: String
    var git = Git()

    static var local: Workspace {
        let support = URL.applicationSupportDirectory.appending(path: "GitGate", directoryHint: .isDirectory)
        return Workspace(directory: support, executable: Bundle.main.executableURL!.path)
    }

    var configURL: URL { directory.appending(path: "workspace.json") }
    var includeURL: URL { directory.appending(path: "gitconfig") }
    func usage(_ id: UUID) -> URL { directory.appending(path: id.uuidString + ".used") }

    func load() throws -> Configuration {
        guard FileManager.default.fileExists(atPath: configURL.path) else { return Configuration() }
        var config = try JSONDecoder().decode(Configuration.self, from: Data(contentsOf: configURL))
        // Discard revoked browser sessions without disabling unrelated accounts or push rules.
        config.credentials.removeAll { $0.oauth?.provider == .github }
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
        guard fd != -1 else { throw GateError("Impossible de verrouiller les réglages GitGate.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw GateError("Les réglages GitGate sont occupés.") }
        try work()
    }

    private func persist(_ config: Configuration, replacing expected: Configuration?, reconnect: Bool) throws {
        let old = try load()
        guard expected == nil || expected == old else {
            throw GateError("Les réglages ont changé. Actualisez et réessayez.")
        }
        let data = try JSONEncoder().encode(config)
        let policy = Keychain.Policy(config)
        let previous = usesVault ? try Keychain.Policy.current() : nil
        let seal = usesVault && policy != previous
        if seal, let previous, previous != Keychain.Policy(old), !reconnect {
            throw GateError("Les règles ont changé hors de GitGate. Vérifiez-les puis reconnectez GitGate.")
        }
        if seal && (previous?.rules.isEmpty == false || config.hasPushRules) {
            try PushGuard.authenticate("Enregistrer les règles de push GitGate")
        }
        do {
            if reconnect || expected == nil || !rulesMatch(config) {
                if config.includes(.https) { try installTransport() }
                try writeRules(config)
            }
            try data.write(to: configURL, options: .atomic)
            if seal { try policy.save() }
        } catch {
            try JSONEncoder().encode(old).write(to: configURL, options: .atomic)
            try? writeRules(old)
            throw error
        }
    }

    private var usesVault: Bool { git.globalFile == nil && directory == Workspace.local.directory }
    private var launcher: URL { git.home.appending(path: ".local/bin/git-remote-gitgate") }
    private var script: String {
        let path = executable.replacingOccurrences(of: "'", with: "'\\''")
        return "#!/bin/sh\n# Managed by GitGate\nexec '\(path)' --remote \"$@\"\n"
    }

    private func installTransport() throws {
        let manager = FileManager.default
        guard usesVault || git.home != FileManager.default.homeDirectoryForCurrentUser else {
            throw GateError("Répertoire de test non isolé.")
        }
        if manager.fileExists(atPath: launcher.path) {
            let existing = try String(contentsOf: launcher, encoding: .utf8)
            guard existing.hasPrefix("#!/bin/sh\n# Managed by GitGate\n") else {
                throw GateError("Un autre programme utilise déjà ~/.local/bin/git-remote-gitgate.")
            }
        }
        try manager.createDirectory(at: launcher.deletingLastPathComponent(), withIntermediateDirectories: true)
        try script.write(to: launcher, atomically: true, encoding: .utf8)
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: launcher.path)
    }

    func rulesMatch(_ config: Configuration) -> Bool {
        guard let expected = try? rulesText(config) else { return false }
        if usesVault && (try? Keychain.Policy.current()) != Keychain.Policy(config) { return false }
        if config.includes(.https) && ((try? String(contentsOf: launcher, encoding: .utf8)) != script ||
            !FileManager.default.isExecutableFile(atPath: launcher.path)) { return false }
        return (try? String(contentsOf: includeURL, encoding: .utf8)) == expected
    }

    private func writeRules(_ config: Configuration) throws {
        try rulesText(config).write(to: includeURL, atomically: true, encoding: .utf8)
    }

    private func rulesText(_ config: Configuration) throws -> String {
        guard [executable, directory.path].allSatisfy({
            $0.hasPrefix("/") && $0.rangeOfCharacter(from: .controlCharacters) == nil
        }) else { throw GateError("Déplacez GitGate dans Applications.") }
        var rules = "# Managed by GitGate\n"
        let shellPath = executable.replacingOccurrences(of: "'", with: "'\\''")
        if config.includes(.https) {
            var prefixes = Set(config.managedHosts.map { $0 + "/" })
            for item in config.credentials {
                let base = item.scope.path + "/"
                if item.repositories.isEmpty { prefixes.insert(base) }
                for name in item.assigned { prefixes.insert(base + name) }
            }
            for path in prefixes.sorted() {
                rules += "[url \(gitConfigValue("gitgate://" + path))]\n\tinsteadOf = \(gitConfigValue("https://" + path))\n"
            }
        }
        if config.includes(.push) && config.hasPushRules {
            let hook = gitConfigValue("'\(shellPath)' --pre-push")
            rules += "[hook \"gitgate\"]\n\tevent = pre-push\n\tcommand = \(hook)\n"
        }
        return rules
    }
}
