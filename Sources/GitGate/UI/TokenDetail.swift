import SwiftUI

/*
 * Show effective access, including group defaults and repository overrides.
 */
struct TokenDetail: View {
    let token: Credential
    let store: Store
    @State private var removing = false
    @State private var renaming = false
    @State private var name = ""

    private var covered: [String] {
        let targets = store.repositories.compactMap(\.target).filter { !$0.ssh && $0.scope == token.scope }
        let names = Set(targets.map(\.repo) + token.repositories + (store.activity[token.id]?.repositories ?? []))
        return names.filter { name in
            let target = Destination(host: token.scope.host, path: [token.scope.owner, name].filter { !$0.isEmpty }.joined(separator: "/"))
            return target.flatMap(store.config.credential(for:))?.id == token.id
        }.sorted()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                DetailHeading(title: token.displayName, subtitle: token.scope.path,
                              symbol: "key", tint: Palette.lilac)
                Spacer()
                Button("Modifier") { name = token.displayName; renaming = true }.buttonStyle(.plain).foregroundStyle(Palette.lilac)
                Menu {
                    Button("Remplacer…") { store.editor = .token(token) }
                    Divider()
                    Button("Supprimer…", systemImage: "trash", role: .destructive) { removing = true }
                } label: { Image(systemName: "ellipsis.circle").font(.title2) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("Actions du jeton")
            }
            DetailGroup("Informations") {
                DetailRow(symbol: "person", color: Palette.sky, title: "Compte") { Text(token.account) }
                separator
                DetailRow(symbol: "calendar", color: Palette.apricot, title: "Expiration") {
                    Text(token.expiry?.formatted(date: .abbreviated, time: .omitted) ?? "Inconnue")
                        .foregroundStyle(token.expired ? Palette.apricot : Palette.muted)
                }
                separator
                DetailRow(symbol: "lock", color: Palette.mint, title: "Stockage") {
                    if (try? Keychain.requireItem(token)) != nil { Text("Trousseau privé GitGate") }
                    else { Button("Remplacer le jeton…") { store.editor = .token(token) } }
                }
            }
            DetailGroup("Dépôts couverts", edit: { store.editor = .scope(token) }) {
                if token.repositories.isEmpty {
                    Text("Tous les dépôts directs de \(token.scope.owner), y compris les futurs, sauf exceptions.")
                        .foregroundStyle(Palette.muted).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
                if covered.isEmpty && !token.repositories.isEmpty {
                    Text("Aucun dépôt associé").foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(covered, id: \.self) { repo in
                    let path = token.scope.path + "/" + repo
                    let row = store.repositories.first { $0.target?.path == path && $0.target?.ssh == false }
                    Button {
                        store.selection = row?.id
                        store.tab = .projects
                    } label: {
                        DetailRow(symbol: "folder", color: Palette.lilac, title: row.map { store.title(for: $0) } ?? repo) {
                            if row != nil { Chevron() } else { Text("Dépôt distant").foregroundStyle(.secondary) }
                        }
                    }.disabled(row == nil)
                }
            }
        }
        .alert("Supprimer « \(token.displayName) » ?", isPresented: $removing) {
            Button("Annuler", role: .cancel) {}
            Button("Supprimer", role: .destructive) {
                do { try store.remove(token) } catch { store.error = error.localizedDescription }
            }
        } message: {
            Text("GitGate retire ce jeton de sa configuration et du trousseau local. Le jeton reste valide chez le fournisseur.")
        }
        .alert("Nom du jeton", isPresented: $renaming) {
            TextField("Nom", text: $name)
            Button("Annuler", role: .cancel) {}
            Button("Enregistrer") {
                var next = store.config
                guard let index = next.credentials.firstIndex(of: token) else { return }
                next.credentials[index].name = name.trimmingCharacters(in: .whitespacesAndNewlines)
                do { try store.commit(next) } catch { store.error = error.localizedDescription }
            }
        }
    }
}
