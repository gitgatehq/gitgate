import Foundation
import os

struct Repository: Identifiable, Hashable, Sendable {
    let directory: URL
    let remote: String?
    let target: Destination?
    let author: String
    let email: String
    var initialized = true
    var localIdentity = false
    var shortPath: String { (directory.path as NSString).abbreviatingWithTildeInPath }
    var title: String {
        guard let target else {
            if ["web", "app", "api", "auth"].contains(name.lowercased()) {
                var parent = directory.deletingLastPathComponent()
                if parent.lastPathComponent == "engineering" { parent.deleteLastPathComponent() }
                return parent.lastPathComponent + "/" + name
            }
            return name
        }
        return [target.scope.owner, target.repo].filter { !$0.isEmpty }.joined(separator: "/")
    }
    var id: String { directory.path + "\0" + (remote ?? "") + "\0" + (target?.path ?? "") }
    var name: String { directory.lastPathComponent }

    func status(_ config: Configuration, connected: Bool) -> RepoStatus {
        guard initialized else { return .uninitialized }
        guard let target else { return remote == nil ? .local : .unsupported }
        if connected && config.includes(.https) && !target.ssh && config.credentials.contains(where: { item in
            item.scope.host == target.scope.host && item.scope.owner.lowercased() == target.scope.owner.lowercased()
                && (item.repositories.isEmpty || item.assigned.contains { $0.lowercased() == target.repo.lowercased() })
                && (item.scope != target.scope || (!item.repositories.isEmpty && !item.assigned.contains(target.repo)))
        }) { return .casing }
        if target.ssh { return .ssh }
        guard connected && config.includes(.https) else { return .inactive }
        guard let item = config.credential(for: target) else { return .noAccount }
        if item.expired { return .expired }
        return .matched
    }
}

enum RepoStatus: String {
    case matched = "Configuré", uninitialized = "Non initialisé"
    case casing = "Casse à vérifier", rejected = "Refusé"
    case expired = "Expiré", local = "Local", unsupported = "Hors gestion", ssh = "SSH"
    case noAccount = "Sans compte", publicRead = "Accès public"
    case missing = "Jeton absent", inactive = "HTTPS inactif"

    var warning: Bool { [.expired, .missing, .casing, .rejected].contains(self) }
}

struct Scan: Sendable {
    var rows: [Repository] = []
    var failures = 0
}

extension Git {
    /*
     * Write only the checked-out repository's common config. Recheck the
     * selected row under Git's lock before publishing the replacement.
     */
    private func editConfig(_ row: Repository, edit: ([String]) throws -> Void) throws {
        guard row.initialized, FileManager.default.fileExists(atPath: row.directory.appending(path: ".git").path)
        else { throw GateError("Dépôt introuvable. Actualisez le projet.") }
        let root = try run(["rev-parse", "--path-format=absolute", "--git-common-dir"], in: row.directory)
        let file = URL(fileURLWithPath: String(root.dropLast())).appending(path: "config")
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw GateError("Fichier de configuration Git invalide.")
        }
        let lock = file.appendingPathExtension("lock")
        let fd = open(lock.path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
        guard fd >= 0 else { throw GateError("Configuration Git occupée.") }
        close(fd)
        var saved = false
        defer { if !saved { try? FileManager.default.removeItem(at: lock) } }
        guard try inspect(row.directory).contains(row) else { throw GateError("Actualisez le dépôt.") }
        try Data(contentsOf: file).write(to: lock)
        let args = ["config", "--file", lock.path, "--no-includes"]
        try edit(args)
        saved = rename(lock.path, file.path) == 0
        guard saved else { throw GateError("Échec de l’enregistrement.") }
    }

    func setAuthor(_ author: GitAuthor?, for row: Repository) throws {
        try author?.validate()
        try editConfig(row) { args in
            if let author {
                _ = try run(args + ["user.name", author.name])
                _ = try run(args + ["user.email", author.email])
            } else {
                for key in ["user.name", "user.email"] {
                    if try !run(args + ["--get-all", key], optional: true).isEmpty {
                        _ = try run(args + ["--unset-all", key])
                    }
                }
            }
        }
    }

    func initialize(_ directory: URL) throws {
        guard !FileManager.default.fileExists(atPath: directory.appending(path: ".git").path),
              !FileManager.default.fileExists(atPath: directory.appending(path: "HEAD").path)
        else { throw GateError("Ce dossier contient déjà des données Git. Actualisez le projet.") }
        _ = try run(["init", "--quiet", "--", directory.path], in: directory)
    }

    func editableRemote(_ row: Repository) -> String? {
        guard let name = row.remote, let target = row.target else { return nil }
        let args = ["config", "--local", "--no-includes", "--get-all"]
        for field in ["pushurl", "url"] {
            guard let raw = try? run(args + ["remote." + name + "." + field], in: row.directory) else { continue }
            let address = String(raw.dropLast())
            guard Destination(remote: address) == target,
                  !address.hasPrefix("https://") || URLComponents(string: address)?.user == nil else { return nil }
            return address
        }
        return nil
    }

    func setRemote(_ address: String, for row: Repository) throws {
        guard let target = Destination(remote: address),
              !address.contains(where: { $0.isWhitespace || $0.isNewline }),
              !address.hasPrefix("https://") || URLComponents(string: address)?.user == nil
        else { throw GateError("Indiquez une URL HTTPS sans identifiants ou une adresse SSH Git.") }
        let name = row.remote ?? "origin"
        guard !name.hasPrefix("-"), !name.contains(where: { $0.isNewline }),
              (try? run(["check-ref-format", "refs/remotes/" + name + "/HEAD"])) != nil
        else { throw GateError("Nom de dépôt distant invalide.") }
        try editConfig(row) { args in
            let key = "remote." + name
            let push = try run(args + ["--get-all", key + ".pushurl"], optional: true)
            let field = key + (push.isEmpty ? ".url" : ".pushurl")
            let values = try run(args + ["-z", "--get-all", field], optional: true).split(separator: "\0")
            if row.remote == nil {
                guard values.isEmpty else { throw GateError("Le dépôt distant existe déjà.") }
                _ = try run(args + [key + ".fetch", "+refs/heads/*:refs/remotes/origin/*"])
            } else if values.count != 1 {
                throw GateError("Plusieurs URL ou configuration externe. Modifiez la destination dans Git.")
            }
            guard row.target != target || values.first.map(String.init) != address else { return }
            _ = try run(args + [field, address])
        }
    }

    func branches(for row: Repository) throws -> [String] {
        let refs = try run(["for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes"], in: row.directory)
        let prefixes = ["refs/heads/", "refs/remotes/" + (row.remote ?? "origin") + "/"]
        var names = Set<String>()
        for ref in refs.split(separator: "\n") {
            guard let prefix = prefixes.first(where: { ref.hasPrefix($0) }) else { continue }
            let name = String(ref.dropFirst(prefix.count))
            if name != "HEAD" { names.insert(name) }
        }
        return names.sorted()
    }

    /*
     * Discover projects without contacting their servers.
     */
    func scan(_ config: Configuration) -> Scan {
        var result = Scan()
        var seen = Set<String>()
        let manager = FileManager.default
        let excluded = [".git", "node_modules", ".build", "DerivedData", ".swiftpm", "Pods", "vendor"]
        let roots = Set(config.folders.map { URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath() })
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
        var pending = Array(roots)
        var directories: [URL] = []
        while let next = pending.popLast() {
            if Task.isCancelled { return result }
            guard seen.insert(next.path).inserted else { continue }
            if manager.fileExists(atPath: next.appending(path: ".git").path) {
                directories.append(next)
                continue
            }
            do {
                let children = try manager.contentsOfDirectory(at: next, includingPropertiesForKeys: Array(keys),
                                                              options: .skipsHiddenFiles)
                for child in children where !excluded.contains(child.lastPathComponent) {
                    let attrs = try child.resourceValues(forKeys: keys)
                    if attrs.isDirectory == true, attrs.isSymbolicLink != true,
                       try child.resourceValues(forKeys: [.isPackageKey]).isPackage != true {
                        pending.append(child.resolvingSymlinksInPath())
                    }
                }
            } catch { result.failures += 1 }
        }

        // Even excluded checkouts count as children of a watched folder.
        for folder in roots {
            guard manager.isReadableFile(atPath: folder.path),
                  !directories.contains(where: { $0.path == folder.path || $0.path.hasPrefix(folder.path + "/") }),
                  config.excludedProjects?.contains(folder.path) != true else { continue }
            result.rows.append(Repository(directory: folder, remote: nil, target: nil, author: "", email: "", initialized: false))
        }

        // Limit simultaneous Git processes and keep cancellation points between batches.
        let checkouts = directories.filter { config.excludedProjects?.contains($0.path) != true }
        let collected = OSAllocatedUnfairLock(initialState: result)
        for start in stride(from: 0, to: checkouts.count, by: 4) {
            if Task.isCancelled { return result }
            DispatchQueue.concurrentPerform(iterations: min(4, checkouts.count - start)) { offset in
                do {
                    let rows = try inspect(checkouts[start + offset])
                    collected.withLock { $0.rows += rows }
                } catch { collected.withLock { $0.failures += 1 } }
            }
        }
        result = collected.withLock { $0 }
        result.rows.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return result
    }

    // Ask Git for the push destination so pushURL and URL rewrites are reflected. Discard raw URLs.
    func inspect(_ directory: URL) throws -> [Repository] {
        let raw = try run(["config", "--includes", "-z", "--get-regexp",
                           #"^(user\.(name|email)|remote\..*\.url)$"#], in: directory, optional: true)
        var author = "", email = ""
        var remotes = Set<String>()
        for entry in raw.split(separator: "\0") {
            let pair = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            let value = String(pair[1])
            switch pair[0] {
            case "user.name": author = value
            case "user.email": email = value
            default:
                remotes.insert(String(pair[0].dropFirst(7).dropLast(4)))
            }
        }
        let local = try !run(["config", "--local", "--no-includes", "--name-only", "--get-regexp",
                              #"^user\.(name|email)$"#], in: directory, optional: true).isEmpty
        if remotes.isEmpty {
            return [Repository(directory: directory, remote: nil, target: nil, author: author, email: email, localIdentity: local)]
        }
        var rows: [Repository] = []
        for remote in remotes.sorted() {
            let urls = try run(["remote", "get-url", "--push", "--all", "--", remote], in: directory)
            for url in urls.split(separator: "\n") {
                let row = Repository(directory: directory, remote: remote, target: Destination(remote: String(url)),
                                     author: author, email: email, localIdentity: local)
                if !rows.contains(where: { $0.id == row.id }) { rows.append(row) }
            }
        }
        return rows
    }
}
