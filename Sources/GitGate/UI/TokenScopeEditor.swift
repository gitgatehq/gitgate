import SwiftUI

struct TokenScopeEditor: View {
    let store: Store
    let item: Credential
    var onSelect: (([String]) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var names: Set<String>
    @State private var extra = ""
    @State private var group: Bool
    @State private var error: String?
    @State private var busy = false

    init(store: Store, item: Credential, onSelect: (([String]) -> Void)? = nil, group: Bool? = nil) {
        self.onSelect = onSelect
        self.store = store
        self.item = item
        _names = State(initialValue: Set(item.assigned))
        _group = State(initialValue: group ?? item.repositories.isEmpty)
    }

    private var choices: [String] {
        let local = store.repositories.compactMap(\.target).filter { !$0.ssh && $0.scope == item.scope }
        return Set(local.map(\.repo) + item.assigned).sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DetailTitle(icon: "key", name: "Dépôts couverts", subtitle: "\(item.displayName) · \(item.scope.path)")
            if !item.scope.owner.isEmpty && !store.config.credentials.contains(where: {
                $0.id != item.id && $0.scope == item.scope && $0.repositories.isEmpty
            }) { Toggle("Tous les dépôts directs de " + item.scope.owner, isOn: $group) }
            if group {
                Text("Inclut les futurs dépôts directs. Un jeton spécifique reste prioritaire.").foregroundStyle(.orange)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(choices, id: \.self) { repo in
                            Toggle(repo, isOn: Binding(get: { names.contains(repo) }, set: { enabled in
                                if enabled { names.insert(repo) } else { names.remove(repo) }
                            }))
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(maxHeight: 180).scrollBounceBehavior(.basedOnSize)
                TextField("Autres dépôts séparés par des virgules", text: $extra)
            }
            if let error { Text(error).foregroundStyle(.orange) }
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer") {
                    let added = extra.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                    let repos = group ? [] : names.union(added).sorted()
                    guard (group || !repos.isEmpty), repos.allSatisfy(Scope.validName) else {
                        error = "Choisissez au moins un dépôt valide."
                        return
                    }
                    if let onSelect {
                        onSelect(repos)
                        dismiss()
                        return
                    }
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await store.revise(item, repositories: repos); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.keyboardShortcut(.defaultAction)
            }
        }.disabled(busy).interactiveDismissDisabled(busy).padding(24).frame(width: 480)
    }
}
