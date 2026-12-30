import SwiftUI

struct ProjectDetail: View {
    let project: Repository
    let store: Store
    @State private var removing = false

    @State private var initializing = false

    var body: some View {
        let style = store.style(for: project)
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 12) {
                DetailHeading(title: store.title(for: project), subtitle: project.shortPath,
                              symbol: style.symbol, tint: style.color)
                Spacer(minLength: 0)
                Button("Modifier") { store.editor = .project(project) }.buttonStyle(.plain).foregroundStyle(Palette.lilac)
                Menu {
                    Button("Afficher dans le Finder", systemImage: "folder") {
                        NSWorkspace.shared.activateFileViewerSelecting([project.directory])
                    }
                    if let target = project.target, let url = target.webURL {
                        Link("Ouvrir le dépôt distant", destination: url)
                    }
                    Divider()
                    Button("Retirer de GitGate…", systemImage: "trash", role: .destructive) { removing = true }
                } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions du projet")
            }
            DetailGroup("Dépôt Git") {
                if project.initialized {
                    remote
                    separator
                    Button { store.editor = .author(project) } label: {
                        DetailRow(symbol: "person", color: Palette.sky, title: "Identité de commit") {
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(project.author.isEmpty ? "Définir" : project.author)
                                if !project.email.isEmpty {
                                    Text(project.email).font(.caption).foregroundStyle(Palette.muted)
                                }
                            }
                            Chevron()
                        }
                    }
                    if let target = project.target {
                        separator
                        access(target)
                    }
                } else {
                    Button { initializing = true } label: {
                        DetailRow(symbol: "arrow.triangle.branch", color: Palette.muted, title: "Git non initialisé") {
                            Text("Initialiser Git").foregroundStyle(Palette.lilac)
                            Chevron()
                        }
                    }
                }
            }
            if let target = project.target { pushRules(target) }
        }
        .alert("Initialiser Git dans « \(project.name) » ?", isPresented: $initializing) {
            Button("Annuler", role: .cancel) {}
            Button("Initialiser") {
                do {
                    try store.workspace.git.initialize(project.directory)
                    try store.reload(project)
                } catch { store.error = error.localizedDescription }
            }
        } message: { Text("Créer un dépôt local dans \(project.directory.path). Aucun fichier ne sera ajouté à un commit.") }
        .alert("Retirer « \(store.title(for: project)) » de GitGate ?", isPresented: $removing) {
            Button("Annuler", role: .cancel) {}
            Button("Retirer", role: .destructive) {
                do { try store.removeProject(project) } catch { store.error = error.localizedDescription }
            }
        } message: {
            Text("Le dossier et toutes ses destinations disparaîtront de la liste. Les fichiers, les jetons et les règles de push sont conservés.")
        }
    }

    private var remote: some View {
        Button { store.editor = .remote(project) } label: {
            DetailRow(symbol: "network", color: Palette.mint, title: project.remote ?? "Dépôt distant") {
                if let target = project.target {
                    Text(target.path).help(target.path)
                } else {
                    Text(project.remote == nil ? "Ajouter un dépôt distant" : "Adresse non prise en charge")
                        .foregroundStyle(Palette.lilac)
                }
                Chevron()
            }
        }
    }

    @ViewBuilder private func access(_ target: Destination) -> some View {
        if target.ssh {
            DetailRow(symbol: "terminal", color: Palette.lilac, title: "Authentification") {
                Text("Clé SSH").foregroundStyle(Palette.muted)
            }
        } else {
            Button { store.editor = .request(target) } label: {
                DetailRow(symbol: "key", color: Palette.lilac, title: "Compte HTTPS") {
                    if let item = store.config.credential(for: target) {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(item.displayName)
                            Text(item.account + (item.repositories.isEmpty ? " · Hérité" : ""))
                                .font(.caption).foregroundStyle(Palette.muted)
                            if item.expired || store.activity[item.id]?.rejected.contains(target.repo) == true {
                                Text(item.expired ? "Jeton expiré" : "Accès refusé pour ce compte")
                                    .font(.caption).foregroundStyle(Palette.apricot)
                            }
                        }
                    } else {
                        Text("Associer un compte").foregroundStyle(Palette.lilac)
                    }
                    Chevron()
                }
            }
        }
    }

    private func pushRules(_ target: Destination) -> some View {
        let rule = store.config.pushRules[target.path] ?? PushRule()
        return DetailGroup("Protection des pushs", edit: { store.editor = .push(project) }) {
            if !store.pushActive {
                Button { store.editor = .push(project) } label: {
                    DetailRow(symbol: "pause.circle", color: Palette.apricot, title: "Protection inactive") {
                        Text(store.needsReconnect ? "Reconnexion requise" : "Configurer").foregroundStyle(Palette.apricot)
                        Chevron()
                    }
                }
                separator
            }
            ForEach(rule.branches.keys.sorted(), id: \.self) { name in
                branch(name, rule.branches[name] ?? rule.mode)
                separator
            }
            branch(rule.branches.isEmpty ? "Toutes les branches" : "Autres branches", rule.mode)
        }
    }

    private func branch(_ name: String, _ mode: PushRule.Mode) -> some View {
        Button { store.editor = .push(project) } label: {
            DetailRow(symbol: "arrow.triangle.branch", color: Palette.mint, title: name) {
                if store.pushActive, mode != .allow { Image(systemName: "lock.fill").foregroundStyle(Palette.mint) }
                Text(mode.label).foregroundStyle(mode == .allow || !store.pushActive ? Palette.muted : Palette.mint)
            }
        }
    }
}

extension Destination {
    var webURL: URL? {
        var components = URLComponents(string: "https://" + scope.host)
        if ssh { components?.port = nil }
        components?.path = "/" + [scope.owner, repo].filter { !$0.isEmpty }.joined(separator: "/")
        return components?.url
    }
}

struct IntegrationAction: View {
    let store: Store
    let feature: Integration
    @State private var error: String?
    @State private var confirming = false

    var body: some View {
        let push = feature == .push
        HStack {
            Label(push ? "Protection inactive" : "HTTPS inactif", systemImage: "pause.circle")
                .foregroundStyle(Palette.apricot)
            Spacer()
            if !store.gitReady {
                Text("Git 2.54 ou ultérieur requis").foregroundStyle(.secondary)
            } else {
                Button(store.needsReconnect ? "Reconnecter Git…" : push ? "Activer la protection…" : "Activer HTTPS…") {
                    confirming = true
                }.buttonStyle(.plain).foregroundStyle(Palette.lilac)
            }
        }
        .font(.callout).padding(.horizontal, 16).frame(minHeight: 44)
        .alert(store.needsReconnect ? "Reconnecter Git à cette copie de GitGate ?" : "Activer sur ce Mac ?", isPresented: $confirming) {
            Button("Annuler", role: .cancel) {}
            Button("Continuer") {
                do { try store.enable(feature) } catch { self.error = error.localizedDescription }
            }
        } message: {
            Text(push ? "GitGate appliquera les règles de push enregistrées sur ce Mac." :
                    "GitGate gérera les dépôts HTTPS des serveurs et comptes configurés.")
        }
        .alert("Activation impossible", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }
}

extension PushRule.Mode {
    var label: String {
        switch self {
        case .allow: "Push libre"
        case .ask: "Confirmation"
        case .touch: "Touch ID"
        }
    }
}
