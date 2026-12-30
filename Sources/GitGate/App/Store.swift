import AppKit
import LocalAuthentication
import Observation

enum Tab: String, CaseIterable {
    case projects = "Projets", tokens = "Comptes"
    var icon: String { self == .projects ? "folder" : "person.crop.circle" }
}

enum Editor: Identifiable {
    case token(Credential?), scope(Credential), author(Repository), project(Repository), add(URL)
    case remote(Repository), request(Destination), push(Repository)
    var id: String {
        switch self {
        case .scope(let item): "scope-\(item.id)"
        case .token(let item): "token-\(item?.id.uuidString ?? "")"
        case .author(let row): row.id
        case .add(let url): url.path
        case .project(let row): "project-" + row.id
        case .remote(let row): "remote-" + row.id
        case .push(let row): "push-" + row.id
        case .request(let target): target.path
        }
    }
}

@MainActor @Observable
final class Store {
    let workspace: Workspace
    var selection: String?
    var settingsSection = SettingsSection.general
    var openToken: UUID?
    private var focusFolder: String?
    private var nextScan = ContinuousClock.now
    private var scanTask: Task<Void, Never>?
    private(set) var connected = false
    private(set) var needsReconnect = false
    var integrations: Set<Integration> {
        connected ? Set(Integration.allCases.filter(config.includes)) : []
    }
    func enabled(_ feature: Integration) -> Bool { connected && config.includes(feature) }
    private(set) var gitVersion: String?
    var gitReady: Bool {
        guard let gitVersion else { return false }
        return gitVersion.compare("2.54.0", options: .numeric) != .orderedAscending
    }
    private(set) var config = Configuration()
    private(set) var repositories: [Repository] = []
    private var publicReads: Set<String> = []
    private(set) var activity: [UUID: Activity] = [:]
    private(set) var global = GitAuthor()
    private let helper: Bool
    private(set) var scanning = false
    private(set) var failures = 0
    var tab = Tab.projects
    var editor: Editor?
    var error: String?

    init(workspace: Workspace = .local, helper: Bool = false) {
        self.helper = helper
        self.workspace = workspace
        refresh()
    }

    /*
     * Workspace refresh and project discovery
     */
    func refresh(onActivation: Bool = false) {
        let previous = config
        if !helper { gitVersion = workspace.git.version }
        do {
            config = try workspace.load()
            connected = try workspace.git.isConnected(to: workspace.includeURL)
            needsReconnect = connected && !workspace.rulesMatch(config)
            publicReads = Set(workspace.publicReads)
            activity = Dictionary(uniqueKeysWithValues: config.credentials.map { ($0.id, workspace.activity($0.id)) })
            if !helper {
                let author = try workspace.git.globalAuthor()
                let changed = author != global || config.folders != previous.folders || config.excludedProjects != previous.excludedProjects
                global = author
                if !onActivation || changed || ContinuousClock.now >= nextScan {
                    scan()
                }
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
            nextScan = ContinuousClock.now.advanced(by: .seconds(30))
            repositories = result.rows
            if let path = focusFolder {
                selection = result.rows.first { $0.directory.path == path || $0.directory.path.hasPrefix(path + "/") }?.id
                focusFolder = nil
            }
            failures = result.failures
            scanning = false
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choisir"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        editor = .add(url.resolvingSymlinksInPath())
    }

    func addProjects(_ rows: [Repository], style: ProjectStyle? = nil) throws {
        guard let first = rows.first else { throw GateError("Sélectionnez un projet.") }
        var update = config
        for row in rows {
            let path = row.directory.path
            if !update.folders.contains(path) { update.folders.append(path) }
            update.excludedProjects?.remove(path)
            if let style { update.styles[path] = style }
        }
        try commit(update)
        selection = first.id
    }

    /* Global identity edits survive Disconnect. */
    func saveGlobal(_ author: GitAuthor) throws {
        try workspace.git.updateGlobal(author: author, replacing: global, include: workspace.includeURL)
        global = author
        scan()
    }

    func saveAuthor(_ author: GitAuthor?, for row: Repository) throws {
        try workspace.git.setAuthor(author, for: row)
        let updated = try reload(row)
        if let author, updated.contains(where: { $0.author != author.name || $0.email != author.email }) {
            throw GateError("Une autre configuration Git a priorité sur cette identité.")
        }
    }

    @discardableResult
    func reload(_ row: Repository) throws -> [Repository] {
        let updated = try workspace.git.inspect(row.directory)
        repositories.removeAll { $0.directory == row.directory }
        repositories += updated
        repositories.sort { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        if scanning { scan() }
        selection = updated.first { $0.remote == row.remote }?.id ?? updated.first?.id
        return updated
    }

    /*
     * Git integration and workspace changes
     */
    var pushActive: Bool { enabled(.push) && gitReady && !needsReconnect }

    func enable(_ feature: Integration) throws {
        if needsReconnect { try reconnect() }
        try activate(integrations.union([feature]))
    }

    private func requireGit() throws {
        gitVersion = workspace.git.version
        guard gitReady else {
            throw GateError("GitGate nécessite Git 2.54 ou ultérieur. Mettez Git à jour et rouvrez GitGate.")
        }
    }

    /* One Git include, with only the features chosen by the user. */
    func reconnect() throws {
        try requireGit()
        guard try workspace.git.isConnected(to: workspace.includeURL) else { throw GateError("GitGate déconnecté.") }
        try workspace.save(config, replacing: config, reconnect: true)
        needsReconnect = false
    }

    func activate(_ selected: Set<Integration>) throws {
        guard selected != integrations else { return }
        guard try workspace.git.isConnected(to: workspace.includeURL) == connected,
              try workspace.load() == config else { throw GateError("Les réglages Git ont changé. Actualisez puis réessayez.") }
        if selected.isEmpty {
            try workspace.git.connect(false, to: workspace.includeURL)
        } else {
            if !selected.isSubset(of: integrations) { try requireGit() }
            var update = config
            update.integrations = selected
            try workspace.save(update, replacing: config, reconnect: !connected)
            config = update
            if !connected { try workspace.git.connect(true, to: workspace.includeURL) }
        }
        connected = !selected.isEmpty
        needsReconnect = false
    }

    func commit(_ draft: Configuration) throws {
        let changedFolders = config.folders != draft.folders
        let changedExclusions = config.excludedProjects != draft.excludedProjects
        let added = draft.folders.first { !config.folders.contains($0) }
        try workspace.save(draft, replacing: config)
        config = draft
        needsReconnect = connected && !workspace.rulesMatch(config)
        if (changedFolders || changedExclusions) && !helper {
            focusFolder = added
            scan()
        }
    }

    func removeProject(_ project: Repository) throws {
        let path = project.directory.path
        var update = config
        update.folders.removeAll { $0 == path }
        update.styles[path] = nil
        var exclusions = update.excludedProjects ?? []
        exclusions.insert(path)
        update.excludedProjects = exclusions
        try commit(update)
        repositories.removeAll { $0.directory == project.directory }
        selection = nil
    }

    /*
     * Token storage and repository assignments
     */
    func saveAccess(_ record: Credential, secret: String, replacing previous: Credential?, request: AccessRequest?) throws {
        guard let request else { return try replace(previous, with: record, token: secret) }
        guard request.accepts(record.account), request.target.scope == record.scope else {
            throw GateError("Ce compte ne correspond pas à la demande Git.")
        }
        // Switching accounts on a rejected repository must not replace its siblings.
        if let previous, previous.account != record.account,
           previous.repositories.isEmpty || previous.assigned.count > 1 {
            var local = record
            local.repositories = [request.target.repo]
            local.excluded = nil
            local.name = nil
            try replace(nil, with: local, token: secret, assigning: request.target)
        } else {
            try replace(previous, with: record, token: secret, assigning: request.target)
        }
    }

    func replace(_ previous: Credential?, with credential: Credential, token: String, preserveUsage: Bool = false, assigning target: Destination? = nil) throws {
        var update = config
        if let previous, !config.credentials.contains(previous) { throw GateError("Actualisez avant de remplacer le jeton.") }
        if let index = update.credentials.firstIndex(where: { $0.id == previous?.id }) {
            update.credentials[index] = credential
        } else { update.credentials.append(credential) }
        if let target { try update.assign(credential.id, to: target) }
        try update.validate()
        try Keychain.insert(token, for: credential)
        do {
            try commit(update)
        } catch {
            try Keychain.remove(credential)
            throw error
        }
        openToken = credential.id
        if let previous {
            let previousUsage = workspace.activity(previous.id)
            let names = previousUsage.repositories.filter { credential.repositories.isEmpty || credential.repositories.contains($0) }
            let entry = Activity(repositories: names,
                                 rejected: preserveUsage ? previousUsage.rejected.intersection(names) : [])
            activity[credential.id] = entry
            try? JSONEncoder().encode(entry).write(to: workspace.usage(credential.id), options: .atomic)
            try discard(previous)
        }
    }

    func associate(_ item: Credential, to target: Destination) async throws {
        guard !target.ssh, item.scope == target.scope, !item.expired, config.credentials.contains(item)
        else { throw GateError("Ce jeton ne peut pas être utilisé pour ce dépôt.") }
        if item.repositories.isEmpty || item.repositories.contains(target.repo) {
            var next = config
            try next.assign(item.id, to: target)
            try commit(next)
        } else {
            try await revise(item, repositories: item.assigned + [target.repo], assigning: target)
        }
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
        catch { throw GateError("Configuration enregistrée. Supprimez l’ancien jeton dans Trousseaux d’accès et révoquez-le sur le serveur.") }
        try? FileManager.default.removeItem(at: workspace.usage(item.id))
    }
}

extension Store {
    func status(for row: Repository) -> RepoStatus {
        if needsReconnect, row.target?.ssh == false { return .inactive }
        var status = row.status(config, connected: connected)
        guard let target = row.target, !target.ssh, enabled(.https) else { return status }
        if status == .matched, let item = config.credential(for: target) {
            if activity[item.id]?.rejected.contains(target.repo) == true { status = .rejected }
            else if (try? Keychain.requireItem(item)) == nil { status = .missing }
        }
        if [.noAccount, .expired, .rejected, .missing].contains(status), publicReads.contains(target.path) {
            return .publicRead
        }
        return status
    }

    /* Push approvals follow the remote destination across clones and worktrees. */
    func setPushRule(_ rule: PushRule, for target: Destination, activating: Bool = false) throws {
        var rules = config.pushRules
        if rule.isProtected {
            try requireGit()
            if rule.needsTouchID && !LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) {
                throw GateError("Configurez Touch ID sur ce Mac pour choisir cette option.")
            }
            for name in rule.branches.keys {
                guard !name.hasPrefix("-"), name != "HEAD",
                      (try? workspace.git.run(["check-ref-format", "refs/heads/" + name])) != nil else {
                    throw GateError("Saisissez le nom exact de la branche, par exemple main ou release/next.")
                }
            }
            if activating { try enable(.push) }
            guard pushActive, try workspace.git.isConnected(to: workspace.includeURL), workspace.rulesMatch(config) else {
                throw GateError("Activez d’abord la protection des pushs.")
            }
            rules[target.path] = rule
        } else {
            rules[target.path] = nil
        }
        var update = config
        update.pushRules = rules
        try commit(update)
    }

    func revise(_ item: Credential, repositories: [String], assigning target: Destination? = nil) async throws {
        guard Set(item.assigned) != Set(repositories) || item.repositories.isEmpty != repositories.isEmpty else { return }
        var copy = item
        copy.id = UUID()
        copy.repositories = repositories
        copy.excluded = nil
        guard config.credentials.contains(item) else { throw GateError("Actualisez avant de modifier ce jeton.") }
        var next = config
        next.credentials.removeAll { $0.id == item.id }
        next.credentials.append(copy)
        if let target { try next.assign(copy.id, to: target) }
        try next.validate()
        let data = try Keychain.read(item)
        try replace(item, with: copy, token: String(decoding: data, as: UTF8.self), preserveUsage: true, assigning: target)
        await ExpiryAlerts.schedule(copy)
    }
}
