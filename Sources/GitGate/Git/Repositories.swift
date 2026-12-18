import Foundation

struct Repository: Identifiable, Hashable, Sendable {
    let directory: URL
    let remote: String?
    let target: Destination?
    let author: String
    let email: String
    var conflictingProfiles = false
    var id: String { directory.path + "\0" + (remote ?? "") + "\0" + (target?.path ?? "") }
    var name: String { directory.lastPathComponent }
    var location: String { target?.scope.path ?? (remote == nil ? "Local only" : "Unmanaged remote") }

    func status(_ config: Configuration, connected: Bool) -> RepoStatus {
        guard let target else { return remote == nil ? .local : .unsupported }
        if conflictingProfiles { return .conflict }
        if let profile = config.identity(for: target.scope), connected {
            if email != profile.email { return .email }
            if author != profile.author { return .author }
        }
        if target.ssh { return .ssh }
        guard let item = config.credential(for: target) else { return .missing }
        if item.expired { return .expired }
        return connected ? .matched : .inactive
    }
}

enum RepoStatus: String, CaseIterable {
    case matched = "Matched", email = "Email differs", author = "Name differs", conflict = "Multiple profiles"
    case expired = "Expired", local = "No remote", unsupported = "Unmanaged", ssh = "SSH"
    case missing = "No credential", inactive = "Inactive"

    var warning: Bool { [.email, .author, .expired, .missing, .conflict].contains(self) }
}

struct Scan: Sendable {
    var rows: [Repository] = []
    var failures = 0
}

extension Git {
    // Remove only the local override shown in the confirmation. A changed value is never replaced.
    func useProfileEmail(_ row: Repository, profile: Identity, config: Configuration) throws {
        guard let target = row.target, config.identity(for: target.scope) == profile, !row.conflictingProfiles,
              try inspect(row.directory, config: config).contains(row) else {
            throw GateError("This repository has changed. Refresh and try again.")
        }
        let current = try run(["config", "--local", "--no-includes", "--get-all", "user.email"],
                              in: row.directory, optional: true)
        guard current == row.email + "\n" else {
            throw GateError("The difference comes from another Git setting. No local email was removed.")
        }
        _ = try run(["config", "--local", "--fixed-value", "--unset", "user.email", row.email], in: row.directory)
    }

    func scan(_ config: Configuration) -> Scan {
        var result = Scan()
        var seen = Set<String>()
        let manager = FileManager.default
        let excluded = [".git", "node_modules", ".build", "DerivedData", ".swiftpm", "Pods", "vendor"]
        for root in config.folders {
            var pending = [URL(fileURLWithPath: root, isDirectory: true).resolvingSymlinksInPath()]
            while let next = pending.popLast() {
                if Task.isCancelled { return result }
                guard seen.insert((next.path as NSString).standardizingPath).inserted else { continue }
                do {
                    if manager.fileExists(atPath: next.appending(path: ".git").path) {
                        result.rows += try inspect(next, config: config)
                        continue
                    }
                    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
                    let children = try manager.contentsOfDirectory(at: next, includingPropertiesForKeys: Array(keys),
                                                                  options: .skipsHiddenFiles)
                    for child in children where !excluded.contains(child.lastPathComponent) {
                        let attrs = try child.resourceValues(forKeys: keys)
                        if attrs.isDirectory == true && attrs.isSymbolicLink != true && attrs.isPackage != true {
                            pending.append(child)
                        }
                    }
                } catch { result.failures += 1 }
            }
        }
        result.rows.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        return result
    }

    // Ask Git for the push destination so pushURL and URL rewrites are reflected. Discard raw URLs.
    func inspect(_ directory: URL, config: Configuration) throws -> [Repository] {
        let raw = try run(["config", "--includes", "-z", "--get-regexp",
                           #"^(user\.(name|email)|remote\..*\.url)$"#], in: directory, optional: true)
        var author = "", email = ""
        var remotes = Set<String>(), identities = Set<UUID>()
        for entry in raw.split(separator: "\0") {
            let pair = entry.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard pair.count == 2 else { continue }
            let value = String(pair[1])
            switch pair[0] {
            case "user.name": author = value
            case "user.email": email = value
            default:
                remotes.insert(String(pair[0].dropFirst(7).dropLast(4)))
                if let scope = Destination(remote: value)?.scope, let profile = config.identity(for: scope) {
                    identities.insert(profile.id)
                }
            }
        }
        if remotes.isEmpty {
            return [Repository(directory: directory, remote: nil, target: nil, author: author, email: email)]
        }
        var rows: [Repository] = []
        for remote in remotes.sorted() {
            let urls = try run(["remote", "get-url", "--push", "--all", "--", remote], in: directory)
            for url in urls.split(separator: "\n") {
                let row = Repository(directory: directory, remote: remote, target: Destination(remote: String(url)),
                                     author: author, email: email, conflictingProfiles: identities.count > 1)
                if !rows.contains(where: { $0.id == row.id }) { rows.append(row) }
            }
        }
        return rows
    }
}
