import SwiftUI

/* The desktop sheet and the first-clone window share the same validation and save path. */
struct TokenEditor: View {
    let store: Store
    let item: Credential?
    let request: AccessRequest?
    let finish: ((Bool) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var destination: String
    @State private var provider: Provider
    @State private var nickname: String
    @State private var username: String
    @State private var repos: [String]
    @State private var choosingRepos = false
    @State private var reviewingImport = false
    @State private var verified: Credential?
    @State private var allRepositories: Bool
    @State private var token = ""
    @State private var selected: Credential?
    @State private var matches: [KeychainImport]
    @State private var importing: KeychainImport?
    @State private var error: String?
    @State private var busy = false
    @State private var manual = false
    @State private var connecting = false
    @State private var settings = false
    private enum Input { case username, token }
    @FocusState private var focus: Input?

    init(store: Store, item: Credential?, request: AccessRequest? = nil, matches: [KeychainImport] = [],
         finish: ((Bool) -> Void)? = nil) {
        self.store = store
        self.item = item
        self.request = request
        self.finish = finish
        _matches = State(initialValue: matches)
        _importing = State(initialValue: matches.count == 1 ? matches.first : nil)
        let scope = item?.scope ?? request?.target.scope
        _destination = State(initialValue: scope?.path ?? "")
        _nickname = State(initialValue: item?.name ?? "")
        _username = State(initialValue: request?.username ?? item?.account ?? "")
        let suggested = store.provider(for: scope?.host ?? "")
        _provider = State(initialValue: item?.provider ?? (request?.username == nil ? suggested : .git))
        _repos = State(initialValue: item?.repositories ?? request.map { [$0.target.repo] } ?? [])
        _allRepositories = State(initialValue: item?.repositories.isEmpty ?? false)
    }

    private var scope: Scope? {
        let path = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        return try? Scope(path.hasPrefix("https://") ? String(path.dropFirst(8)) : path)
    }

    private var canShare: Bool {
        guard let scope, !scope.owner.isEmpty else { return false }
        if item == nil, let request, store.config.credential(for: request.target) != nil { return false }
        return item != nil || !store.config.credentials.contains { $0.scope == scope && $0.repositories.isEmpty }
    }
    private var isFirstVisit: Bool {
        guard let request else { return false }
        return !store.config.credentials.contains { $0.scope.host == request.target.scope.host }
    }

    private var reusable: [Credential] {
        guard finish != nil, let request, item == nil else { return [] }
        return request.reusable(in: store.config)
    }

    private var client: OAuthClient? {
        guard let scope else { return nil }
        return store.config.clients[scope.host] ?? item?.oauth
    }

    private var title: String {
        if let client, !manual, selected == nil { return "Connexion à " + client.name }
        if !matches.isEmpty { return "Importer du trousseau" }
        if request == nil || finish == nil { return item == nil ? "Ajouter un compte" : "Remplacer l’accès" }
        return item == nil ? "Authentification requise" : "Vérifier l’accès"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            header
            if let item, let request {
                let rejected = store.activity[item.id]?.rejected.contains(request.target.repo) == true
                Text(item.oauth != nil ? "Reconnectez le compte de \(item.account) pour \(item.target)." : item.expired ? "Ce jeton a expiré. Remplacez-le pour \(item.target)." :
                        rejected ? "Git a refusé cet accès. Vérifiez les permissions ou remplacez le jeton pour \(item.target)." :
                        "Jeton absent du trousseau. Remplacez-le pour \(item.target).")
                    .foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
            }
            if isFirstVisit, finish != nil, let request {
                Text("Première connexion à \(request.target.scope.host). Vérifiez l’adresse du serveur avant de continuer.")
                    .foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
            }
            if request == nil && item == nil {
                destinationField.disabled(connecting)
                if destination.isEmpty {
                    HStack {
                        ForEach(Provider.hosted.keys.sorted(), id: \.self) { host in
                            Button(Provider.suggested(for: host).rawValue) { destination = host }
                        }
                    }.buttonStyle(.link)
                }
            }
            if matches.isEmpty { accountPicker.disabled(connecting) }
            if selected == nil && item == nil {
                if let scope, scope.owner.isEmpty, Provider.hosted[scope.host] != nil {
                    Text("Ajoutez /organisation ou /utilisateur après le serveur.").font(.callout).foregroundStyle(.secondary)
                } else {
                    repositoryScope.disabled(connecting)
                }
            }
            if let client, let scope, !manual, selected == nil {
                BrowserLogin(client: client, scope: scope, complete: { account, session in
                    let list = try selection(scope)
                    var record = Credential(scope: scope, repositories: list, account: account,
                                            provider: client.provider, oauth: client, name: item?.name)
                    record.excluded = item?.excluded
                    try store.saveAccess(record, secret: session.encoded(), replacing: item, request: request)
                    close(true)
                }, busy: $connecting, error: $error)
                .disabled(!connecting && (try? selection(scope)) == nil)
                if !connecting {
                    Button(matches.isEmpty ? "Utiliser un jeton personnel" : "Utiliser le trousseau ou un jeton personnel") {
                        manual = true
                    }.buttonStyle(.link)
                }
            } else if let selected {
                Text("Utiliser le compte de \(selected.account) pour ce dépôt supplémentaire.")
                    .foregroundStyle(.secondary)
            } else if matches.isEmpty {
                if scope != nil || item != nil { tokenFields }
            } else {
                importFields
            }
            if client != nil && manual && !connecting && selected == nil {
                Button("Connexion par navigateur") { manual = false; token = ""; error = nil }.buttonStyle(.link)
            }
            if let error { Text(error).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true) }
            if !connecting { Divider(); actions }
        }
        .disabled(busy).interactiveDismissDisabled(busy || connecting)
        .font(.system(size: 14)).padding(22).frame(width: 520).controlSize(.large)
        .tint(Palette.adaptiveMint).preferredColorScheme(.dark)
        .onChange(of: scope?.host) { _, host in
            token = ""
            error = nil
            manual = false
            provider = store.provider(for: host ?? "")
        }
        .onChange(of: provider) { verified = nil; error = nil }
        .onChange(of: token) { verified = nil; error = nil }
        .sheet(isPresented: $settings) { OAuthSettings(store: store) }
        .sheet(isPresented: $reviewingImport) { ImportReview(store: store) { dismiss() } }
        .sheet(isPresented: $choosingRepos) {
            if let scope {
                let draft = Credential(scope: scope, repositories: repos, account: username, name: nickname)
                TokenScopeEditor(store: store, item: draft, onSelect: { names in
                    repos = names
                    allRepositories = names.isEmpty
                }, group: allRepositories)
            }
        }
        .onChange(of: importing) { allRepositories = false }
        .onChange(of: scope) { allRepositories = false; repos = []; verified = nil }
        .onChange(of: matches.isEmpty, initial: true) { _, showForm in
            guard showForm else { return }
            if item == nil { allRepositories = false }
            if reusable.count == 1 { selected = reusable.first }
            if selected == nil, request != nil || item != nil {
                focus = provider == .git && username.isEmpty ? .username : .token
            }
        }
    }

    private var header: some View {
        HStack(spacing: 13) {
            Image(systemName: client != nil && !manual ? "person.crop.circle" : matches.isEmpty ? "key" : "tray.and.arrow.down")
                .font(.system(size: 21, weight: .medium)).foregroundStyle(Palette.adaptiveMint)
                .frame(width: 44, height: 44)
                .background(Palette.adaptiveMint.opacity(0.10), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .semibold)).tracking(-0.4)
                if let path = request?.target.path ?? item?.target {
                    Text(path).font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Color.secondary).textSelection(.enabled).lineLimit(3).truncationMode(.middle).help(path)
                }
            }
        }
    }

    /* A Keychain match is only a suggestion. The secret never enters the form. */
    private var importFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle").font(.system(size: 18)).foregroundStyle(Color.secondary)
                if matches.count == 1, let importing {
                    Text(importing.account).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        .help(importing.account)
                } else {
                    Picker("Compte du trousseau", selection: $importing) {
                        Text("Choisir un compte").tag(KeychainImport?.none)
                        ForEach(matches, id: \.self) { match in
                            Text(match.account).tag(Optional(match))
                        }
                    }.labelsHidden().controlSize(.regular)
                }
                Spacer()
                Button("Utiliser un autre jeton") {
                    matches = []
                    importing = nil
                    error = nil
                }.buttonStyle(.plain).foregroundStyle(Palette.adaptiveMint).font(.system(size: 13, weight: .medium)).fixedSize()
            }
            Text("L’original reste accessible en dehors de GitGate. Pour un accès exclusif, créez un jeton dédié.")
                .foregroundStyle(Color.secondary).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if busy { ProgressView().controlSize(.small) }
            if !matches.isEmpty && finish != nil && (client == nil || manual) {
                Label("Continuez uniquement si vous avez lancé cette commande Git.", systemImage: "exclamationmark.shield")
                    .font(.system(size: 12)).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let item, !item.expired, let request, store.activity[item.id]?.rejected.contains(request.target.repo) == true {
                Button("Réessayer ce jeton") { close(true) }.buttonStyle(.plain).foregroundStyle(Palette.adaptiveMint)
            }
            if item == nil && request == nil && scope == nil {
                Button("Importer du trousseau…") { reviewingImport = true }.buttonStyle(.link)
            }
            if let scope, Provider.hosted[scope.host] == nil, client == nil, finish == nil, selected == nil, matches.isEmpty {
                Button("Configurer un serveur privé…") { settings = true }.buttonStyle(.link)
            }
            Spacer(minLength: 0)
            Button("Annuler") { close(false) }.keyboardShortcut(.cancelAction)
            if (client == nil || manual || selected != nil) && matches.isEmpty {
                Button(finish == nil ? "Enregistrer" : isFirstVisit ? "Autoriser et continuer" : "Continuer", action: submit)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(selected == nil && token.isEmpty)
            } else if !matches.isEmpty && (client == nil || manual) {
                Button(finish == nil ? "Importer le jeton" : "Importer et continuer", action: submit)
                    .buttonStyle(.borderedProminent).disabled(importing == nil)
            }
        }
    }

    @ViewBuilder private var accountPicker: some View {
        if !reusable.isEmpty {
            Picker("Compte", selection: Binding(get: { selected?.id }, set: { id in
                selected = reusable.first { $0.id == id }
                token = ""
            })) {
                Text("Nouveau compte").tag(UUID?.none)
                ForEach(reusable) { record in
                    Text("\(record.displayName) · \(record.account)").tag(Optional(record.id))
                }
            }
        }
    }

    /*
     * Account lookup only runs on explicit validation or save.
     */
    private var destinationField: some View {
        let local = store.repositories.compactMap(\.target).filter { !$0.ssh }.map(\.scope.path)
        let known = Set(local + store.config.credentials.map(\.scope.path) + Array((store.config.oauthClients ?? [:]).keys))
        return Field(name: "Serveur et groupe") {
            HStack {
                TextField("github.com/organisation", text: $destination)
                if !known.isEmpty {
                    Menu("Choisir") {
                        ForEach(known.sorted(), id: \.self) { path in
                            Button(path) { destination = path }
                        }
                    }.fixedSize()
                }
            }
        }
    }

    @ViewBuilder private var tokenFields: some View {
        if finish == nil {
            Field(name: "Nom du jeton") {
                TextField(scope.map { $0.owner.isEmpty ? $0.host : $0.owner } ?? "Nom facultatif", text: $nickname)
            }
        }
        Field(name: "Jeton d’accès") {
            SecureField("Collez le jeton", text: $token).focused($focus, equals: .token)
        }
        if let scope {
            if provider == .git {
                Field(name: "Identifiant Git") {
                    TextField("Nom d’utilisateur", text: $username).disabled(request?.username != nil)
                        .focused($focus, equals: .username).onSubmit { focus = .token }
                }
            } else if let verified {
                Label("Compte · " + verified.account, systemImage: "checkmark.circle.fill").foregroundStyle(Palette.adaptiveMint)
            } else {
                HStack {
                    Text("Compte").foregroundStyle(.secondary)
                    Spacer()
                    Button("Vérifier sur " + scope.host) { verify(scope) }
                        .buttonStyle(.link).disabled(token.isEmpty)
                }
            }
            HStack {
                if let url = provider.createURL(for: scope) {
                    Link("Créer un jeton ↗", destination: url)
                }
                Spacer()
                Menu("Options du serveur") {
                    ForEach(Provider.choices(for: scope.host), id: \.self) { choice in
                        Button(choice == .git ? "Saisir l’identifiant" : "Vérifier via " + choice.rawValue) {
                            provider = choice
                        }
                    }
                }.menuStyle(.borderlessButton).fixedSize()
            }.font(.callout).foregroundStyle(.secondary)
        }
    }

    private func verify(_ scope: Scope) {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do {
                let draft = Credential(scope: scope, repositories: repos, account: username, provider: provider)
                let result = try await provider.prepare(draft, token: token)
                guard request?.accepts(result.account) != false else { throw GateError("Ce jeton appartient à un autre compte.") }
                verified = result
            } catch { self.error = error.localizedDescription }
        }
    }

    @ViewBuilder private var repositoryScope: some View {
        if let scope {
            if request != nil {
                if canShare {
                    Toggle("Utiliser aussi pour tous les dépôts directs de \(scope.owner)", isOn: $allRepositories)
                    if allRepositories {
                        Text("Inclut les futurs dépôts. Les jetons spécifiques restent prioritaires.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            } else {
                Button { choosingRepos = true } label: {
                    HStack {
                        Text("Dépôts couverts")
                        Spacer()
                        Text(allRepositories ? "Tous les dépôts directs" : repos.isEmpty ? "Sélectionner" : repos.joined(separator: ", "))
                            .foregroundStyle(Palette.adaptiveMint).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.caption)
                    }.padding(12).background(.white.opacity(0.06), in: .rect(cornerRadius: 9))
                }.buttonStyle(.plain)
            }
        }
    }

    /* Manual entry, reuse and import share the same completion path. */
    private func submit() {
        guard !busy, importing != nil || selected != nil || !token.isEmpty else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false }
            do { try await save(); close(true) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func close(_ success: Bool) {
        token = ""
        if let finish { finish(success) } else { dismiss() }
    }

    private func save() async throws {
        if let importing {
            try importing.save(to: store, allRepositories: allRepositories)
            return
        }
        if let selected, let request {
            try await store.associate(selected, to: request.target)
            return
        }
        guard let scope, request == nil || request?.target.scope == scope else {
            throw GateError("Indiquez le serveur et son groupe éventuel, par exemple git.example.org/equipe.")
        }
        let list = try selection(scope)
        var record = Credential(scope: scope, repositories: list, account: username, provider: provider,
                                name: nickname.trimmingCharacters(in: .whitespacesAndNewlines))
        record.excluded = item?.excluded
        if let verified, verified.provider == provider, verified.scope == scope {
            record.account = verified.account
            record.expiry = verified.expiry
        } else {
            record = try await provider.prepare(record, token: token)
        }
        try store.saveAccess(record, secret: token, replacing: item, request: request)
        token = ""
        await ExpiryAlerts.schedule(record)
    }

    private func selection(_ scope: Scope) throws -> [String] {
        guard scope == self.scope else { throw GateError("La destination a changé.") }
        let list = allRepositories && canShare ? [] : repos
        guard (allRepositories && canShare || !list.isEmpty), list.allSatisfy(Scope.validName), Set(list).count == list.count else {
            throw GateError("Sélectionnez les dépôts couverts.")
        }
        return list
    }
}
