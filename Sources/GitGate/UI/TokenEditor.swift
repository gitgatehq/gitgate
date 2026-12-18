import SwiftUI

/* The desktop sheet and the first-clone window share the same validation and save path. */
struct TokenEditor: View {
    let store: Store
    let item: Credential?
    let request: AccessRequest?
    private let supportsTouchID: Bool
    let finish: ((Bool) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var destination: String
    @State private var provider: Provider
    @State private var username: String
    @State private var repos: String
    @State private var allRepositories: Bool
    @State private var token = ""
    @State private var protected: Bool
    @State private var selected: Credential?
    @State private var matches: [KeychainImport]
    @State private var importing: KeychainImport?
    @State private var error: String?
    @State private var busy = false
    private enum Input { case username, token }
    @FocusState private var focus: Input?

    init(store: Store, item: Credential?, request: AccessRequest? = nil, matches: [KeychainImport] = [],
         supportsTouchID: Bool = Keychain.hasAppIdentity, finish: ((Bool) -> Void)? = nil) {
        self.store = store
        self.item = item
        self.request = request
        self.supportsTouchID = supportsTouchID
        self.finish = finish
        _matches = State(initialValue: matches)
        _importing = State(initialValue: matches.count == 1 ? matches.first : nil)
        let scope = item?.scope ?? request?.target.scope
        _destination = State(initialValue: scope?.path ?? "")
        _username = State(initialValue: request?.username ?? item?.account ?? "")
        _provider = State(initialValue: item?.provider ?? (request?.username == nil ? .suggested(for: scope?.host ?? "") : .git))
        _repos = State(initialValue: item?.repositories.joined(separator: ", ") ?? request?.target.repo ?? "")
        _allRepositories = State(initialValue: item?.repositories.isEmpty ?? false)
        let preferTouchID = supportsTouchID && UserDefaults.standard.bool(forKey: "preferTouchID")
        _protected = State(initialValue: item?.biometric ?? preferTouchID)
    }

    private var scope: Scope? {
        let path = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        return try? Scope(path.hasPrefix("https://") ? String(path.dropFirst(8)) : path)
    }

    private var canShare: Bool { scope?.owner.isEmpty == false }
    private var isFirstVisit: Bool {
        guard let request else { return false }
        return !store.config.credentials.contains { $0.scope.host == request.target.scope.host }
    }

    private var reusable: [Credential] {
        guard let request, item == nil else { return [] }
        return request.reusable(in: store.config)
    }

    private var title: String {
        if !matches.isEmpty { return "Import from Keychain" }
        if request == nil { return item == nil ? "Add access" : "Replace token" }
        return item == nil ? "Authentication required" : "Check access"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let item, let request {
                let rejected = store.activity[item.id]?.rejected.contains(request.target.repo) == true
                Text(item.expired ? "This token has expired. Replace it for \(item.target)." :
                        rejected ? "Git reported a rejection. Check repository permissions or replace the token for \(item.target)." :
                        "Token missing from Keychain. Replace it for \(item.target).")
                    .foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true)
            }
            if matches.isEmpty, isFirstVisit, let request {
                Text("First connection to \(request.target.scope.host). Check the server address before continuing.")
                    .foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true)
            }
            if request == nil && item == nil {
                Field(name: "Server and optional group") {
                    TextField("git.example.org/team", text: $destination)
                }
            }
            if matches.isEmpty {
                accessFields
            } else {
                importFields
            }
            if selected == nil {
                if item == nil { repositoryScope }
                protection
            }
            if let error { Text(error).foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true) }
            Hairline()
            actions
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .font(.system(size: 14)).padding(24).frame(width: 520).controlSize(.large)
        .foregroundStyle(Ink.text).background(Ink.panel).tint(Ink.mint).preferredColorScheme(.dark)
        .onChange(of: scope?.host) { _, host in
            token = ""
            error = nil
            provider = .suggested(for: host ?? "")
        }
        .onChange(of: provider) { error = nil }
        .onChange(of: importing) { allRepositories = false }
        .onChange(of: scope) { allRepositories = false }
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
            Image(systemName: matches.isEmpty ? "server.rack" : "key.horizontal")
                .font(.system(size: 21, weight: .medium)).foregroundStyle(Ink.mint)
                .frame(width: 44, height: 44)
                .background(Ink.mint.opacity(0.10), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 20, weight: .semibold)).tracking(-0.4)
                if let path = request?.target.path ?? item?.target {
                    Text(path).font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Ink.muted).textSelection(.enabled).lineLimit(3).truncationMode(.middle).help(path)
                }
            }
        }
    }

    /* A Keychain match is only a suggestion. The secret never enters the form. */
    private var importFields: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle").font(.system(size: 18)).foregroundStyle(Ink.muted)
                if matches.count == 1, let importing {
                    Text(importing.account).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        .help(importing.account)
                } else {
                    Picker("Keychain account", selection: $importing) {
                        Text("Choose an account").tag(KeychainImport?.none)
                        ForEach(matches, id: \.self) { match in
                            Text(match.account).tag(Optional(match))
                        }
                    }.labelsHidden().controlSize(.regular)
                }
                Spacer()
                Button("Use another token") {
                    matches = []
                    importing = nil
                    error = nil
                }.buttonStyle(.plain).foregroundStyle(Ink.mint).font(.system(size: 13, weight: .medium)).fixedSize()
            }
            Text("Import a personal access token. The original stays in Keychain. GitGate can’t renew browser sign-ins.")
                .foregroundStyle(Ink.muted).font(.system(size: 13)).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if busy { ProgressView().controlSize(.small) }
            if !matches.isEmpty {
                Label("Continue only if you ran this Git command.", systemImage: "exclamationmark.shield")
                    .font(.system(size: 12)).foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true)
            }
            if let item, !item.expired, let request, store.activity[item.id]?.rejected.contains(request.target.repo) == true {
                Button("Retry saved token") { close(true) }.buttonStyle(.plain).foregroundStyle(Ink.mint)
            }
            Spacer(minLength: 0)
            Button("Cancel") { close(false) }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
            if matches.isEmpty {
                Button(request == nil ? "Save to Keychain" : isFirstVisit ? "Trust & continue" : "Continue", action: submit)
                    .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled(selected == nil && token.isEmpty)
            } else {
                Button("Import & continue", action: submit)
                    .buttonStyle(ActionStyle(primary: true)).disabled(importing == nil)
            }
        }
    }

    @ViewBuilder private var accessFields: some View {
        if !reusable.isEmpty {
            Picker("Token", selection: Binding(get: { selected?.id }, set: { id in
                selected = reusable.first { $0.id == id }
                token = ""
            })) {
                Text("New token").tag(UUID?.none)
                ForEach(reusable) { record in
                    Text("Use \(record.account) · \(record.repositories.joined(separator: ", "))").tag(Optional(record.id))
                }
            }
        }
        if let selected {
            Text("Allow the saved token for \(selected.account) on this additional repository.")
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
        } else {
            tokenFields
        }
    }

    @ViewBuilder private var tokenFields: some View {
        HStack {
            Picker("Account", selection: $provider) {
                ForEach(Provider.choices(for: scope?.host ?? ""), id: \.self) { option in
                    Text(option.rawValue).tag(option)
                }
            }.fixedSize()
            Spacer()
            if let scope, let url = provider.createURL(for: scope) {
                Link("Create token ↗", destination: url).foregroundStyle(Ink.mint)
            }
        }
        if provider == .git {
            Field(name: "Username") {
                TextField("Git username", text: $username).disabled(request?.username != nil)
                    .focused($focus, equals: .username).onSubmit { focus = .token }
            }
        }
        Field(name: "Access token") {
            SecureField("Paste your token", text: $token).focused($focus, equals: .token).onSubmit(submit)
        }
    }

    /* A server without a group can only have explicit repository names. */
    @ViewBuilder private var repositoryScope: some View {
        if let scope, canShare {
            if request != nil {
                RepositoryScopePicker(group: scope.owner, allRepositories: $allRepositories)
            } else {
                Toggle("All repositories directly under \(scope.path)", isOn: $allRepositories)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if request == nil, !allRepositories || !canShare {
            Field(name: "Repositories") { TextField("web, api", text: $repos) }
        }
    }

    @ViewBuilder private var protection: some View {
        if supportsTouchID {
            HStack(spacing: 9) {
                Image(systemName: "touchid").font(.system(size: 18)).foregroundStyle(Ink.muted)
                Text("Require Touch ID")
                Spacer()
                Toggle("Require Touch ID", isOn: $protected).labelsHidden().toggleStyle(.switch)
                    .controlSize(.regular).disabled(item?.biometric == true && request != nil)
            }
        } else {
            Label("Login Keychain · Touch ID unavailable in this build", systemImage: "lock")
                .foregroundStyle(Ink.muted).font(.system(size: 13))
        }
    }

    /* Both paths save through Store and let the original Git operation resume. */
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
            try importing.save(to: store, biometric: protected, allRepositories: allRepositories)
            return
        }
        if let selected, let request {
            try await store.extend(selected, to: request.target)
            return
        }
        guard let scope, request == nil || request?.target.scope == scope else {
            throw GateError("Enter a server and optional group, like git.example.org/team.")
        }
        let list: [String] = allRepositories && canShare ? [] : repos.components(separatedBy: ",").map { value in
            let name = value.trimmingCharacters(in: .whitespaces)
            return request == nil && item == nil && name.hasSuffix(".git") ? String(name.dropLast(4)) : name
        }
        guard list.allSatisfy(Scope.validName), Set(list).count == list.count else {
            throw GateError("Enter distinct repository names, separated by commas.")
        }
        guard !protected || Keychain.hasAppIdentity else { throw GateError("This token requires a provisioned build.") }
        let draft = Credential(scope: scope, repositories: list, account: username, provider: provider, biometric: protected)
        let record = try await provider.prepare(draft, token: token)
        guard request?.accepts(record.account) != false else {
            throw GateError("This token belongs to a different account than the Git username.")
        }
        try store.replace(item, with: record, token: token)
        token = ""
        await ExpiryAlerts.schedule(record)
    }
}
