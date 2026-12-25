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
            throw GateError("Indiquez un serveur et un groupe, par exemple git.example.org/equipe.")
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
            throw GateError("Indiquez un serveur valide et son port éventuel.")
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
        if remote.hasPrefix("gitgate://") {
            self.init(remote: "https://" + remote.dropFirst(10))
            return
        }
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
            throw GateError("Vérifiez le nom et l’adresse e-mail de l’auteur.")
        }
    }
}

struct Credential: Identifiable, Codable, Equatable, Sendable {
    var id = UUID()
    var scope: Scope
    var repositories: [String]
    var account: String
    var provider: Provider = .git
    var oauth: OAuthClient?
    var expiry: Date?
    var name: String?
    // Narrow a binding without reading or rewriting the displaced secret.
    // An empty repository list is reserved for an entire group.
    var excluded: Set<String>?
    var assigned: [String] { repositories.filter { excluded?.contains($0) != true } }
    var displayName: String { name.flatMap { $0.isEmpty ? nil : $0 } ?? label }

    var label: String {
        if scope.owner.isEmpty { return repositories.count == 1 ? repositories[0] : scope.host }
        return repositories.count == 1 ? "\(scope.owner)/\(repositories[0])" : scope.owner
    }
    var target: String { scope.path + "/" + (repositories.isEmpty ? "*" : repositories.sorted().joined(separator: ", ")) }
    var expired: Bool { expiry.map { $0 <= Date() } ?? false }

    // Bind secret lookup to the original destination even if metadata is edited outside the app.
    var key: String {
        let client = oauth.map { "|\($0.provider.rawValue)|\($0.id)" } ?? ""
        let binding = SHA256.hash(data: Data("\(target)|\(account)\(client)".utf8))
        return (oauth == nil ? "" : "oauth|") + id.uuidString + "|" + Data(binding).base64EncodedString()
    }
}

enum Integration: String, Codable, CaseIterable {
    case https, push
}

struct ProjectStyle: Codable, Equatable, Sendable {
    var name: String?
    var symbol = "folder"
    var tint = "lilac"
}

struct Configuration: Codable, Equatable, Sendable {
    var format = 2
    var integrations: Set<Integration> = [.https, .push]
    var credentials: [Credential] = []
    var oauthClients: [String: OAuthClient]?
    var folders: [String] = []
    var excludedProjects: Set<String>?
    var styles: [String: ProjectStyle] = [:]
    var pushRules: [String: PushRule] = [:]
    var hasPushRules: Bool { !pushRules.isEmpty }

    func includes(_ feature: Integration) -> Bool { integrations.contains(feature) }

    func credential(for target: Destination) -> Credential? {
        guard !target.ssh else { return nil }
        let group = credentials.filter { $0.scope == target.scope }
        let exact = group.filter { $0.assigned.contains(target.repo) }
        let matches = exact.isEmpty ? group.filter { $0.repositories.isEmpty } : exact
        return matches.count == 1 ? matches.first : nil
    }

    mutating func assign(_ id: UUID, to target: Destination) throws {
        guard !target.ssh, let index = credentials.firstIndex(where: { $0.id == id }),
              credentials[index].scope == target.scope, !credentials[index].expired,
              credentials[index].repositories.isEmpty || credentials[index].repositories.contains(target.repo)
        else { throw GateError("Jeton incompatible avec ce dépôt.") }
        for i in credentials.indices where credentials[i].scope == target.scope {
            if i == index {
                credentials[i].excluded?.remove(target.repo)
            } else if credentials[i].assigned.contains(target.repo) {
                var excluded = credentials[i].excluded ?? []
                excluded.insert(target.repo)
                credentials[i].excluded = excluded
            }
        }
    }

    func validate() throws {
        guard format == 2 else { throw GateError("Format de configuration invalide.") }
        for (path, rule) in pushRules {
            guard Destination(remote: "https://" + path)?.path == path, rule.isProtected else {
                throw GateError("Règle de push invalide.")
            }
        }
        for (host, client) in clients { try client.validate(host: host) }
        var targets = Set<String>()
        for item in credentials {
            if let client = item.oauth {
                try client.validate(host: item.scope.host)
                guard client.provider == item.provider else { throw GateError("Fournisseur incorrect.") }
            }
            guard Scope.validAccount(item.account), !item.scope.owner.isEmpty || !item.repositories.isEmpty,
                  item.repositories.allSatisfy(Scope.validName),
                  item.excluded?.isSubset(of: item.repositories) != false else {
                throw GateError("Vérifiez le serveur, le compte et les noms des dépôts.")
            }
            for repo in item.repositories.isEmpty ? ["*"] : item.assigned {
                guard targets.insert(item.scope.path + "/" + repo).inserted else {
                    throw GateError("Un jeton est déjà associé. Pour le changer, ouvrez le projet et cliquez sur Compte HTTPS.")
                }
            }
        }
        for scope in credentials.map(\.scope) {
            guard try Scope(scope.path) == scope else { throw GateError("Groupe invalide.") }
        }
        guard Set(credentials.map(\.id)).count == credentials.count else {
            throw GateError("Jeton en double.")
        }
    }
}
