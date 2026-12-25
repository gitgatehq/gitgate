import SwiftUI
import LocalAuthentication

struct PushRuleEditor: View {
    let store: Store
    let target: Destination
    let row: Repository?
    @Environment(\.dismiss) private var dismiss
    @State private var draft: PushRule
    @State private var branch = ""
    @State private var choosing = false
    @State private var confirming = false
    @State private var suggestions: [String] = []
    @State private var error: String?
    private let touchAvailable = LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)

    init(store: Store, target: Destination, row: Repository? = nil) {
        self.store = store
        self.target = target
        self.row = row
        _draft = State(initialValue: store.config.pushRules[target.path] ?? PushRule())
    }

    private var requiresActivation: Bool {
        draft.isProtected && !store.pushActive
    }

    private func save() {
        do {
            try store.setPushRule(draft, for: target, activating: requiresActivation)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }

    var body: some View {
        VStack(spacing: 0) {
            DetailTitle(icon: "checkmark.shield", name: "Protection des pushs", subtitle: target.path)
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            if !store.pushActive { IntegrationAction(store: store, feature: .push) }
            Form {
                Section {
                    picker("Par défaut", $draft.mode)
                } footer: {
                    Text("Pour les tags et les branches sans règle spécifique.")
                }
                Section("Branches spécifiques") {
                    ForEach(draft.branches.keys.sorted(), id: \.self) { name in
                        HStack {
                            Image(systemName: "arrow.triangle.branch").foregroundStyle(Palette.mint)
                            picker(name, Binding(get: { draft.branches[name] ?? draft.mode },
                                                 set: { draft.branches[name] = $0 }))
                            Button("Retirer la règle de \(name)", systemImage: "minus.circle") { draft.branches[name] = nil }
                                .labelStyle(.iconOnly).buttonStyle(.borderless)
                        }
                    }
                    Button("Ajouter une branche", systemImage: "plus") {
                        branch = ""
                        choosing = true
                    }.popover(isPresented: $choosing, arrowEdge: .bottom) { branchList }
                }
                if !touchAvailable { Text("Configurez Touch ID sur ce Mac pour l’utiliser.").foregroundStyle(.secondary) }
                Text("Les pushs HTTPS gérés sont vérifiés avant envoi. Pour SSH et les autres accès, le hook local peut être ignoré. Protégez aussi la branche sur le serveur.")
                    .foregroundStyle(.secondary)
            }.formStyle(.grouped)
            Divider()
            HStack {
                if let error { Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(requiresActivation ? "Activer et enregistrer…" : "Enregistrer") {
                    if requiresActivation { confirming = true } else { save() }
                }.keyboardShortcut(.defaultAction)
                .disabled((draft.isProtected && !store.gitReady) || draft == (store.config.pushRules[target.path] ?? PushRule()))
            }.padding(16)
        }.frame(width: 500, height: 480)
        .alert("Activer la protection sur ce Mac ?", isPresented: $confirming) {
            Button("Annuler", role: .cancel) {}
            Button("Activer et enregistrer") { save() }
        } message: {
            Text("Git utilisera cette copie de GitGate et appliquera les règles enregistrées pour tous les dépôts de ce Mac.")
        }
        .task {
            guard let row else { return }
            let git = store.workspace.git
            suggestions = await Task.detached { (try? git.branches(for: row)) ?? [] }.value
        }
    }

    private var branchList: some View {
        let query = branch.trimmingCharacters(in: .whitespacesAndNewlines)
        let options = suggestions.filter { draft.branches[$0] == nil && (query.isEmpty || $0.localizedStandardContains(query)) }
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Rechercher ou saisir une branche", text: $branch).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(alignment: .leading) {
                    if !query.isEmpty && !suggestions.contains(query) && draft.branches[query] == nil {
                        option(query, custom: true)
                    }
                    ForEach(options, id: \.self) { name in option(name) }
                    if options.isEmpty && query.isEmpty { Text("Saisissez un nom de branche.").foregroundStyle(.secondary) }
                }
            }.frame(maxHeight: 180).scrollBounceBehavior(.basedOnSize)
        }.frame(width: 300).padding(14)
    }

    private func option(_ name: String, custom: Bool = false) -> some View {
        Button {
            draft.branches[name] = draft.mode == .allow ? .ask : draft.mode
            choosing = false
        } label: {
            Label(custom ? "Ajouter « \(name) »" : name, systemImage: "arrow.triangle.branch")
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).padding(6).contentShape(.rect)
        }.buttonStyle(.plain)
    }

    private func picker(_ label: String, _ mode: Binding<PushRule.Mode>) -> some View {
        Picker(label, selection: mode) {
            ForEach(PushRule.Mode.allCases, id: \.self) { choice in
                Text(choice.label).tag(choice).disabled(choice == .touch && !touchAvailable)
            }
        }
    }
}
