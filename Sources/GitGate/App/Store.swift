import AppKit
import Observation

enum Tab: String, CaseIterable {
    case access = "Access", identities = "Identities"
    var icon: String {
        switch self {
        case .access: "key"
        case .identities: "person"
        }
    }
}

enum Editor: Identifiable {
    case token(Credential?), identity(Identity?), global, settings, repository(Repository)
    var id: String {
        switch self {
        case .token(let item): "token-\(item?.id.uuidString ?? "")"
        case .identity(let item): "identity-\(item?.id.uuidString ?? "")"
        case .global: "global"
        case .settings: "settings"
        case .repository(let row): "repository-\(row.id)"
        }
    }
}

@MainActor @Observable
final class Store {
    private let workspace: Workspace
    private var scanTask: Task<Void, Never>?
    private(set) var connected = false
    private(set) var config = Configuration()
    private(set) var repositories: [Repository] = []
    private(set) var activity: [UUID: Activity] = [:]
    private(set) var global = GitAuthor()
    private let helper: Bool
    private(set) var scanning = false
    private(set) var failures = 0
    var tab = Tab.access
    var filter = ""
    var editor: Editor?
    var error: String?
    var expanded: UUID?
    var search = ""
    var status: RepoStatus?

    var organizations: [String] {
        let owners = config.credentials.map(\.scope.owner) + config.identities.flatMap(\.scopes).map(\.owner)
        return Set(owners + repositories.compactMap(\.target?.scope.owner)).subtracting([""]).sorted()
    }

    var credentials: [Credential] {
        config.credentials.filter { filter.isEmpty || $0.scope.owner == filter }
    }

    var profiles: [Identity] {
        config.identities.filter { filter.isEmpty || $0.scopes.contains(where: { $0.owner == filter }) }
    }

    func knownRepositories(for identity: Identity) -> Set<Destination> {
        var result = Set(repositories.compactMap(\.target).filter { identity.scopes.contains($0.scope) })
        for item in config.credentials where identity.scopes.contains(item.scope) {
            let names = item.repositories + (activity[item.id]?.repositories ?? [])
            for repo in names {
                let path = item.scope.owner.isEmpty ? repo : item.scope.owner + "/" + repo
                if let target = Destination(host: item.scope.host, path: path) {
                    result.insert(target)
                }
            }
        }
        return result
    }

    var visibleRepos: [Repository] {
        repositories.filter { row in
            (filter.isEmpty || row.target?.scope.owner == filter)
            && (status == nil || status == row.status(config, connected: connected))
            && (search.isEmpty || [row.name, row.email, row.location].contains { $0.localizedCaseInsensitiveContains(search) })
        }
    }

    /* Local state and read-only discovery */

    init(workspace: Workspace = .local, helper: Bool = false) {
        self.helper = helper
        self.workspace = workspace
        refresh()
    }

    func refresh() {
        do {
            config = try workspace.load()
            connected = try workspace.git.isConnected(to: workspace.includeURL)
            activity = Dictionary(uniqueKeysWithValues: config.credentials.map { ($0.id, workspace.activity($0.id)) })
            if !helper {
                global = try workspace.git.globalAuthor()
                scan()
            }
        } catch { self.error = error.localizedDescription }
    }

    private func scan() {
        scanTask?.cancel()
        scanning = true
        let git = workspace.git, snapshot = config
        scanTask = Task {
            let job = Task.detached(priority: .userInitiated) { git.scan(snapshot) }
            let result = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            repositories = result.rows
            failures = result.failures
            scanning = false
            if !organizations.contains(filter) { filter = "" }
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add folders"
        guard panel.runModal() == .OK else { return }
        var update = config
        update.folders = Set(update.folders + panel.urls.map { $0.resolvingSymlinksInPath().path }).sorted()
        do { try commit(update) } catch { self.error = error.localizedDescription }
    }

    /* Global identity edits survive Disconnect. */
    func saveGlobal(_ author: GitAuthor) throws {
        try workspace.git.updateGlobal(author: author, replacing: global, include: workspace.includeURL)
        global = author
        scan()
    }

    /* Repository overrides and organization profiles */

    func useProfileEmail(_ row: Repository, profile: Identity) throws {
        guard try workspace.git.isConnected(to: workspace.includeURL), try workspace.load() == config else {
            throw GateError("Check Git integration and refresh this repository.")
        }
        try workspace.git.useProfileEmail(row, profile: profile, config: config)
        scan()
    }

    func connect(_ enabled: Bool) throws {
        if enabled {
            try workspace.save(config, replacing: config, reconnect: true)
        }
        try workspace.git.connect(enabled, to: workspace.includeURL)
        connected = enabled
        scan()
    }

    func commit(_ update: Configuration) throws {
        try workspace.save(update, replacing: config)
        config = update
        if !organizations.contains(filter) { filter = "" }
        if !helper { scan() }
    }

    func save(_ profile: Identity) throws {
        var update = config
        if let index = update.identities.firstIndex(where: { $0.id == profile.id }) {
            update.identities[index] = profile
        } else { update.identities.append(profile) }
        try commit(update)
        filter = ""
        expanded = profile.id
    }

    /* A replacement is saved before removing the old Keychain item. */
    func replace(_ previous: Credential?, with credential: Credential, token: String) throws {
        var update = config
        if let previous, !config.credentials.contains(previous) { throw GateError("Refresh before replacing this token.") }
        if let index = update.credentials.firstIndex(where: { $0.id == previous?.id }) {
            update.credentials[index] = credential
        } else { update.credentials.append(credential) }
        try update.validate()
        try Keychain.insert(token, for: credential)
        do {
            try commit(update)
        } catch {
            try Keychain.remove(credential)
            throw error
        }
        filter = ""
        if let previous {
            activity[credential.id] = activity[previous.id].map {
                Activity(repositories: $0.repositories.filter { credential.repositories.isEmpty || credential.repositories.contains($0) })
            }
            if let entry = activity[credential.id] {
                try? JSONEncoder().encode(entry).write(to: workspace.usage(credential.id), options: .atomic)
            }
            try discard(previous)
        }
    }

    func extend(_ item: Credential, to target: Destination) async throws {
        guard !target.ssh, item.scope == target.scope, !item.expired, !item.repositories.isEmpty,
              config.credential(for: target) == nil, config.credentials.contains(item) else {
            throw GateError("This token cannot be used for that repository.")
        }
        var expanded = item
        expanded.id = UUID()
        expanded.repositories.append(target.repo)
        let secret = try String(decoding: Keychain.read(item), as: UTF8.self)
        try replace(item, with: expanded, token: secret)
        await ExpiryAlerts.schedule(expanded)
    }

    func remove(_ item: Credential) throws {
        var update = config
        update.credentials.removeAll { $0.id == item.id }
        try commit(update)
        try discard(item)
    }

    private func discard(_ item: Credential) throws {
        activity[item.id] = nil
        ExpiryAlerts.cancel(item)
        do { try Keychain.remove(item) }
        catch { throw GateError("Configuration saved, but the old Keychain entry remains. Remove it in Keychain Access and revoke the old token on the server.") }
        try? FileManager.default.removeItem(at: workspace.usage(item.id))
    }
}
