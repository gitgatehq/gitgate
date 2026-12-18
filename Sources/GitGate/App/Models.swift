import CryptoKit
import Foundation

struct GateError: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/* Match a server and its full group path, including any nested groups. */

struct Scope: Codable, Hashable, Sendable {
    let host: String
    let owner: String
    var path: String { owner.isEmpty ? host : "\(host)/\(owner)" }

    init(_ value: String) throws {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false)
        guard value.utf8.count <= 2048, parts.dropFirst().allSatisfy({ Self.validName(String($0)) }) else {
            throw GateError("Enter a server and group, like git.example.org/team.")
        }
        host = try Self.server(String(parts[0]))
        owner = parts.dropFirst().joined(separator: "/")
    }

    static func server(_ input: String) throws -> String {
        let server = input.lowercased()
        let address = server.split(separator: ":", omittingEmptySubsequences: false)
        guard (1...2).contains(address.count), !address[0].isEmpty, server.count <= 253,
              address[0].split(separator: ".", omittingEmptySubsequences: false)
                .allSatisfy({ $0.wholeMatch(of: /[a-z0-9](?:[a-z0-9-]*[a-z0-9])?/) != nil }),
              address.count == 1 || (address[1].wholeMatch(of: /[1-9][0-9]*/) != nil && UInt16(address[1]) != nil) else {
            throw GateError("Enter a valid server name and optional port.")
        }
        return server
    }

    static func validName(_ value: String) -> Bool {
        value.wholeMatch(of: /[a-zA-Z0-9_.~+ @-]{1,255}/) != nil && value != "." && value != ".."
            && value == value.trimmingCharacters(in: .whitespaces)
    }

    static func validAccount(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 255 && !value.contains(":")
            && value == value.trimmingCharacters(in: .whitespacesAndNewlines)
            && value.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

struct Destination: Hashable, Sendable {
    let scope: Scope
    let repo: String
    let ssh: Bool
    var path: String { "\(scope.path)/\(repo)" }

    init?(host: String, path: String, ssh: Bool = false) {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !host.contains("/"), let last = parts.last, !last.isEmpty,
              let scope = try? Scope(([host] + parts.dropLast().map(String.init)).joined(separator: "/")) else { return nil }
        let name = String(last)
        let repo = name.hasSuffix(".git") ? String(name.dropLast(4)) : name
        guard Scope.validName(repo) else { return nil }
        self.scope = scope
        self.repo = repo
        self.ssh = ssh
    }

    init?(remote: String) {
        if remote.hasPrefix("git@") {
            let parts = remote.dropFirst(4).split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            self.init(host: String(parts[0]), path: String(parts[1]), ssh: true)
            return
        }
        guard let url = URLComponents(string: remote),
              url.scheme == "https" || url.scheme == "ssh",
              url.password == nil, url.user == nil || url.scheme == "https" || url.user == "git",
              url.query == nil, url.fragment == nil, let host = url.host,
              url.percentEncodedPath.hasPrefix("/") else { return nil }
        self.init(host: host + (url.port.map { ":\($0)" } ?? ""),
                  path: String(url.path.dropFirst()), ssh: url.scheme == "ssh")
    }
}

/* Commit identities and access are independent. Only public metadata goes to disk. */

struct GitAuthor: Equatable, Sendable {
    var name = ""
    var email = ""

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !name.contains(where: { "<>".contains($0) }),
              email.wholeMatch(of: /[^@<>\s]+@[^@<>\s]+/) != nil,
              (name + email).rangeOfCharacter(from: .controlCharacters) == nil else {
            throw GateError("Enter a Git name and email address on one line each.")
        }
    }
}

struct Identity: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var author: String
    var email: String
    var scopes: [Scope]
}

struct Credential: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var scope: Scope
    var repositories: [String]
    var account: String
    var provider: Provider = .git
    var permissions: String?
    var expiry: Date?
    var biometric: Bool

    var label: String {
        if scope.owner.isEmpty { return repositories.count == 1 ? repositories[0] : scope.host }
        return repositories.count == 1 ? "\(scope.owner)/\(repositories[0])" : scope.owner
    }
    var target: String { scope.path + "/" + (repositories.isEmpty ? "*" : repositories.sorted().joined(separator: ", ")) }
    var expired: Bool { expiry.map { $0 <= Date() } ?? false }

    // Bind secret lookup to the original destination even if metadata is edited outside the app.
    var key: String {
        let binding = SHA256.hash(data: Data("\(target)|\(account)|\(biometric)".utf8))
        return id.uuidString + "|" + Data(binding).base64EncodedString()
    }
}

struct Configuration: Codable, Equatable, Sendable {
    var credentials: [Credential] = []
    var identities: [Identity] = []
    var folders: [String] = []

    func identity(for scope: Scope) -> Identity? {
        identities.first { $0.scopes.contains(scope) }
    }

    func credential(for target: Destination) -> Credential? {
        guard !target.ssh else { return nil }
        let group = credentials.filter { $0.scope == target.scope }
        let exact = group.filter { $0.repositories.contains(target.repo) }
        let matches = exact.isEmpty ? group.filter { $0.repositories.isEmpty } : exact
        return matches.count == 1 ? matches.first : nil
    }

    func validate() throws {
        for profile in identities {
            try GitAuthor(name: profile.author, email: profile.email).validate()
            guard !profile.name.isEmpty, profile.name.rangeOfCharacter(from: .controlCharacters) == nil,
                  !profile.scopes.isEmpty else {
                throw GateError("Enter a profile name and at least one organization.")
            }
        }
        var targets = Set<String>()
        for item in credentials {
            guard Scope.validAccount(item.account), !item.scope.owner.isEmpty || !item.repositories.isEmpty,
                  item.repositories.allSatisfy(Scope.validName) else {
                throw GateError("Check the server, account and repository names.")
            }
            for repo in item.repositories.isEmpty ? ["*"] : item.repositories {
                guard targets.insert(item.scope.path + "/" + repo).inserted else {
                    throw GateError("This destination already has access. Replace its token instead.")
                }
            }
        }
        let scopes = identities.flatMap(\.scopes)
        for scope in scopes + credentials.map(\.scope) {
            guard try Scope(scope.path) == scope else { throw GateError("Invalid organization.") }
        }
        guard Set(scopes).count == scopes.count else {
            throw GateError("Each host and organization can belong to only one identity.")
        }
        guard Set(credentials.map(\.id)).count == credentials.count,
              Set(identities.map(\.id)).count == identities.count else {
            throw GateError("Duplicate record.")
        }
    }
}
