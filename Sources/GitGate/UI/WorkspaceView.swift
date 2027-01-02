import SwiftUI

struct WorkspaceView: View {
    @Bindable var store: Store
    @Environment(\.openSettings) private var openSettings
    @AppStorage("groupProjectsByOrganization") private var grouped = true
    @AppStorage("collapsedProjectGroups") private var collapsedGroups = ""
    @State private var search = ""
    @FocusState private var searching: Bool

    var body: some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let projects = store.repositories.filter { row in
            query.isEmpty || store.title(for: row).localizedStandardContains(query) || row.directory.path.localizedStandardContains(query)
                || row.target?.path.localizedStandardContains(query) == true
        }
        let tokens = store.config.credentials.filter { item in
            query.isEmpty || item.displayName.localizedStandardContains(query)
                || item.account.localizedStandardContains(query) || item.target.localizedStandardContains(query)
        }
        let groups = grouped && store.tab == .projects ? ProjectGroup.sections(for: projects) : []
        let project = projects.first { $0.id == store.selection } ?? groups.first?.rows.first ?? projects.first
        let token = tokens.first { $0.id == store.openToken } ?? tokens.first
        HStack(spacing: 0) {
            sidebar(projects, groups, tokens, project, token, filtering: !query.isEmpty)
                .frame(width: 250).background(Palette.sidebar)
            Rectangle().fill(Palette.line).frame(width: 1)
            ZStack {
                if store.tab == .projects && store.scanning && project == nil && query.isEmpty {
                    ProgressView()
                } else {
                    ScrollView {
                        detail(project, token, filtering: !query.isEmpty)
                            .frame(maxWidth: 780, alignment: .leading)
                            .padding(.horizontal, 28)
                            .padding(.vertical, 24)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.canvas)
        }
        .frame(minWidth: 770, minHeight: 448)
        .foregroundStyle(Color(white: 0.94))
        .tint(Palette.lilac)
        .toolbar { toolbar }
        .onChange(of: store.tab) { search = "" }
        .onChange(of: project?.id) {
            if store.tab == .projects, store.selection == nil { store.selection = project?.id }
        }
        .onChange(of: search) {
            if store.tab == .projects { store.selection = project?.id ?? store.selection }
            else { store.openToken = token?.id ?? store.openToken }
        }
        .toolbarBackground(Color(white: 0.125), for: .windowToolbar)
        .toolbarBackground(.visible, for: .windowToolbar)
        .sheet(item: $store.editor) { editor in
            switch editor {
            case .token(let item): TokenEditor(store: store, item: item)
            case .scope(let item): TokenScopeEditor(store: store, item: item)
            case .author(let row): AuthorEditor(store: store, row: row)
            case .project(let row): ProjectEditor(store: store, row: row)
            case .add(let url): ProjectDiscovery(store: store, folder: url)
            case .remote(let row): RemoteEditor(store: store, row: row)
            case .push(let row):
                if let target = row.target { PushRuleEditor(store: store, target: target, row: row) }
            case .request(let target): RequestEditor(store: store, target: target)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if store.editor == nil && !store.scanning { store.refresh(onActivation: true) }
        }
    }

    @ViewBuilder private func detail(_ project: Repository?, _ token: Credential?, filtering: Bool) -> some View {
        if filtering && (store.tab == .projects ? project == nil : token == nil) {
            Text("Aucun résultat").foregroundStyle(Palette.muted)
        } else if store.tab == .projects {
            if let project {
                ProjectDetail(project: project, store: store).id(project.id)
            } else {
                ContentUnavailableView("Ajouter un projet", systemImage: "folder.badge.plus",
                    description: Text("Cliquez sur + Projet pour choisir un dossier."))
            }
        } else if let token {
            TokenDetail(token: token, store: store).id(token.id)
        } else {
            ContentUnavailableView("Aucun compte", systemImage: "person.crop.circle",
                description: Text("Connectez un compte ou ajoutez un jeton personnel."))
        }
    }

    /*
     * The native toolbar keeps the window draggable and the traffic lights
     * in their usual positions at every window size.
     */
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    let selected = store.tab == tab
                    Button {
                        store.tab = tab
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: tab.icon)
                            Text(tab.rawValue)
                        }
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 99, height: 27)
                        .foregroundStyle(selected ? .white : Palette.muted)
                        .background(selected ? Color.white.opacity(0.13) : .clear, in: .capsule)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .keyboardShortcut(tab == .projects ? "1" : "2")
                }
            }
            .padding(3)
            .background(Color.black.opacity(0.27), in: .capsule)
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.flexible, placement: .primaryAction)
        }
        ToolbarItem(placement: .primaryAction) {
            let projects = store.tab == .projects
            let addTitle = projects ? "Ajouter un projet" : "Ajouter un compte"
            Button {
                search = ""
                if projects { store.chooseFolder() }
                else { store.editor = .token(nil) }
            } label: {
                Label(projects ? "Projet" : "Compte", systemImage: "plus")
                    .labelStyle(.titleAndIcon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(minWidth: 80, minHeight: 28)
                    .background(.white, in: .rect(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .help(addTitle)
            .accessibilityLabel(addTitle)
            .keyboardShortcut("n")
        }
    }

    private var searchBar: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField(store.tab == .projects ? "Rechercher un projet" : "Rechercher un compte", text: $search)
                .textFieldStyle(.plain)
                .focused($searching)
                .onExitCommand { search = "" }
                .onSubmit { searching = false }
            if !search.isEmpty {
                Button("Effacer", systemImage: "xmark.circle.fill") { search = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(Palette.muted)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(Color.white.opacity(searching ? 0.1 : 0.065), in: .rect(cornerRadius: 8))
    }

    /*
     * A search reveals matching projects without changing saved disclosure states.
     */
    private var collapsed: Set<String> {
        get { Set(collapsedGroups.split(separator: "\n").map(String.init)) }
        nonmutating set { collapsedGroups = newValue.sorted().joined(separator: "\n") }
    }

    private var groupingButton: some View {
        let action = grouped ? "Dégrouper les projets" : "Grouper par organisation"
        return Button {
            grouped.toggle()
        } label: {
            Image(systemName: grouped ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(grouped ? Palette.lilac : Palette.muted)
                .frame(width: 30, height: 30)
                .background(grouped ? Palette.lilac.opacity(0.12) : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action)
        .help(action)
    }

    private func groupHeader(_ group: ProjectGroup, expanded: Bool, filtering: Bool) -> some View {
        Button {
            if expanded { collapsed.insert(group.id) }
            else { collapsed.remove(group.id) }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.system(size: 10, weight: .semibold)).frame(width: 11)
                Text(group.title).font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(group.rows.count.formatted()).font(.system(size: 11)).monospacedDigit()
            }
            .foregroundStyle(Palette.muted)
            .padding(.horizontal, 10).frame(height: 28).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(filtering)
        .accessibilityValue(expanded ? "Déplié" : "Replié")
        .help(group.title)
    }

    private func projectRow(_ row: Repository, selected: Bool) -> some View {
        let style = store.style(for: row)
        let status = store.status(for: row)
        let title = style.name ?? (grouped ? row.target?.repo ?? row.title : row.title)
        return SidebarRow(title: title, subtitle: store.subtitle(for: row, status: status), symbol: style.symbol,
                          tint: style.color, dot: status.dot, selected: selected) {
            store.selection = row.id
        }
        .contextMenu {
            Button("Modifier le projet…") { store.editor = .project(row) }
            Button("Afficher dans le Finder") { NSWorkspace.shared.activateFileViewerSelecting([row.directory]) }
        }
    }

    private func sidebar(_ projects: [Repository], _ groups: [ProjectGroup], _ tokens: [Credential],
                         _ project: Repository?, _ token: Credential?, filtering: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                GateMark.logo.frame(width: 19, height: 19)
                Text("GitGate").font(.system(size: 17, weight: .semibold))
            }
            .padding(.leading, 17).padding(.top, 17)
            HStack(spacing: 6) {
                searchBar
                if store.tab == .projects { groupingButton }
            }.padding(.horizontal, 12).padding(.vertical, 12)
            ScrollViewReader { reader in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        if store.tab == .projects {
                            if grouped {
                                ForEach(groups) { group in
                                    let expanded = filtering || !collapsed.contains(group.id)
                                    groupHeader(group, expanded: expanded, filtering: filtering)
                                    if expanded {
                                        ForEach(group.rows) { row in projectRow(row, selected: row.id == project?.id) }
                                    }
                                }
                            } else {
                                ForEach(projects) { row in projectRow(row, selected: row.id == project?.id) }
                            }
                        } else {
                            ForEach(tokens) { item in
                                SidebarRow(title: item.displayName, subtitle: item.account + " · " + item.scope.host,
                                           symbol: item.oauth == nil ? "key" : "person.crop.circle", tint: item.oauth == nil ? Palette.lilac : Palette.mint, dot: item.expired ? Palette.apricot : nil,
                                           selected: item.id == token?.id) {
                                    store.openToken = item.id
                                }
                            }
                        }
                    }
                    .id(grouped)
                    .padding(.horizontal, 10)
                }
                .onChange(of: grouped) {
                    if let project { reader.scrollTo(project.id) }
                }
            }
            if store.failures > 0 {
                Text("Dossiers illisibles · \(store.failures)").foregroundStyle(Palette.apricot).padding(.leading, 22)
            }
            if !store.gitReady || store.needsReconnect || !store.connected {
                Button {
                    if store.needsReconnect && store.gitReady {
                        do { try store.reconnect() } catch { store.error = error.localizedDescription }
                    } else {
                        store.settingsSection = .general
                        openSettings()
                    }
                } label: {
                    Label(!store.gitReady ? "Git 2.54 requis" : store.needsReconnect ? "Reconnecter Git…" : "Activer GitGate…",
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(Palette.apricot)
                }.buttonStyle(.plain).padding(.horizontal, 22).padding(.vertical, 12)
            }
            Divider()
            SettingsLink {
                Label("Réglages", systemImage: "gearshape")
                    .foregroundStyle(Palette.muted)
            }.buttonStyle(.plain).padding(.horizontal, 22).padding(.vertical, 15)
        }
    }
}
