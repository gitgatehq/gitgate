import SwiftUI

struct RequestEditor: View {
    let store: Store
    let target: Destination
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var adding = false
    @State private var matches: [KeychainImport] = []
    @State private var busy = false
    @State private var error: String?

    private var choices: [Credential] {
        store.config.credentials.filter { $0.scope == target.scope && !$0.expired }
    }

    var body: some View {
        let current = store.config.credential(for: target)
        VStack(alignment: .leading, spacing: 16) {
            DetailTitle(icon: "key", name: "Choisir un compte", subtitle: target.path)
            if !store.enabled(.https) || store.needsReconnect {
                IntegrationAction(store: store, feature: .https)
            }
            if let current, current.expired || store.activity[current.id]?.rejected.contains(target.repo) == true {
                Text(current.expired ? "Le jeton actuel a expiré." : "Le serveur a refusé ce compte pour ce dépôt.")
                    .foregroundStyle(Palette.apricot)
            }
            if !choices.isEmpty {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(choices) { token in
                            Button { selected = token.id } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: selected == token.id ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected == token.id ? Palette.mint : Palette.muted)
                                    TitleRow(name: token.displayName, subtitle: token.account + " · " + token.scope.host)
                                    if token.repositories.isEmpty { Text("Par défaut").foregroundStyle(.secondary) }
                                }
                                .padding(12)
                                .background(Color.white.opacity(selected == token.id ? 0.075 : 0.03), in: .rect(cornerRadius: 9))
                            }.buttonStyle(.plain)
                        }
                    }
                }.frame(maxHeight: 230).scrollBounceBehavior(.basedOnSize)
            } else {
                Text("Aucun compte disponible pour \(target.scope.path).").foregroundStyle(.secondary)
            }
            HStack {
                Button("Ajouter un compte", systemImage: "plus") { matches = []; adding = true }.buttonStyle(.link)
                if current == nil && store.enabled(.https) && !store.needsReconnect {
                    Button("Importer du trousseau…") {
                        matches = KeychainImport.matches(for: AccessRequest(target: target), in: store.config)
                        if matches.isEmpty { error = "Aucun accès correspondant dans le trousseau." }
                        else { error = nil; adding = true }
                    }.buttonStyle(.link)
                }
                Spacer()
                if let current {
                    Button("Voir le compte") {
                        store.openToken = current.id
                        store.tab = .tokens
                        dismiss()
                    }.buttonStyle(.link)
                }
            }
            if let error { Text(error).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Associer") {
                    guard let token = choices.first(where: { $0.id == selected }) else { return }
                    busy = true
                    Task {
                        defer { busy = false }
                        do { try await store.associate(token, to: target); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }.keyboardShortcut(.defaultAction).disabled(selected == nil || selected == current?.id)
            }
        }
        .onAppear { selected = current?.id }
        .disabled(busy).interactiveDismissDisabled(busy).padding(24).frame(width: 480)
        .sheet(isPresented: $adding) {
            TokenEditor(store: store, item: nil, request: AccessRequest(target: target), matches: matches)
        }
        .onChange(of: current?.id) { _, id in
            if adding && id != nil { dismiss() }
        }
    }
}

/* Review metadata first. A shared host item is imported once per group,
   limited to the exact selected repositories. Ambiguous accounts stay manual. */
struct ImportReview: View {
    let store: Store
    let imported: () -> Void
    @State private var candidates: [Destination: KeychainImport] = [:]
    @State private var chosen = Set<Destination>()
    @State private var error: String?
    @State private var checking = true
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Importer depuis le trousseau").font(.title2.bold())
            if !store.enabled(.https) || store.needsReconnect {
                IntegrationAction(store: store, feature: .https)
            } else if store.scanning || checking {
                ProgressView().controlSize(.small)
            } else {
                Text("Sélectionnez les accès à copier. Les originaux resteront dans le trousseau.")
                    .foregroundStyle(Color.secondary)
                if candidates.isEmpty {
                    Text("Aucun jeton unique trouvé pour les dépôts HTTPS sans compte associé.")
                } else {
                    ScrollView {
                        ForEach(candidates.keys.sorted(by: { $0.path < $1.path }), id: \.self) { target in
                            Toggle(isOn: Binding(get: { chosen.contains(target) }, set: { _ in chosen.formSymmetricDifference([target]) })) {
                                TitleRow(name: target.path, subtitle: candidates[target]?.account ?? "")
                            }.padding(.vertical, 7)
                        }
                    }.frame(maxHeight: 230)
                }
            }
            if let error { Text(error).foregroundStyle(Color.orange) }
            HStack {
                Spacer()
                Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction)
                if store.enabled(.https) && !checking && !store.scanning && !candidates.isEmpty {
                    Button("Importer (\(chosen.count))") { save() }.buttonStyle(.borderedProminent).disabled(chosen.isEmpty)
                }
            }
        }.padding(24).frame(width: 530)
        .task(id: store.enabled(.https) && !store.scanning && !store.needsReconnect) {
            guard store.enabled(.https) && !store.scanning && !store.needsReconnect else { return }
            checking = true
            let snapshot = store.config
            let targets = Set(store.repositories.compactMap(\.target).filter { !$0.ssh })
            let found = await Task.detached {
                var found: [Destination: KeychainImport] = [:]
                for target in targets {
                    let matches = KeychainImport.matches(for: AccessRequest(target: target), in: snapshot)
                    if matches.count == 1 { found[target] = matches[0] }
                }
                return found
            }.value
            guard !Task.isCancelled else { return }
            chosen.formIntersection(found.keys)
            candidates = found
            checking = false
        }
    }

    private func save() {
        do {
            let entries = chosen.compactMap { candidates[$0] }
            for group in Dictionary(grouping: entries, by: \.group).values {
                try group[0].save(to: store, selected: group)
                for entry in group { chosen.remove(entry.target) }
            }
            dismiss()
            imported()
        } catch { self.error = error.localizedDescription }
    }
}
