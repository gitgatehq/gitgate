import SwiftUI

struct OAuthSettings: View {
    let store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var host = ""
    @State private var provider = Provider.gitlab
    @State private var clientID = ""
    @State private var error: String?

    private var server: String { host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var builtIn: Bool { Provider.hosted[server] != nil }
    private var client: OAuthClient {
        OAuthClient(provider: provider,
                    id: clientID.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DetailTitle(icon: "network", name: "Connexion par navigateur",
                        subtitle: "GitLab.com est déjà configuré.")
            ForEach((store.config.oauthClients ?? [:]).keys.filter { Provider.hosted[$0] == nil }.sorted(), id: \.self) { key in
                HStack {
                    Button(key) { host = key }.buttonStyle(.link)
                    Spacer()
                    Text(store.config.clients[key]?.name ?? "").foregroundStyle(.secondary)
                    Button("Retirer") { save(nil, for: key) }.buttonStyle(.link)
                }
            }
            Field(name: "Serveur privé") {
                TextField("git.exemple.fr", text: $host)
            }
            if builtIn {
                Text(server == "github.com" ? "GitHub utilise un jeton personnel dans Comptes." : "Utilisez directement Comptes → Ajouter un compte.").foregroundStyle(Palette.mint)
            } else {
                Picker("Service", selection: $provider) {
                    Text("GitLab").tag(Provider.gitlab)
                    Text("Forgejo").tag(Provider.forgejo)
                }.pickerStyle(.segmented)
                Text("Application publique (PKCE) · URL de retour").foregroundStyle(.secondary)
                Text(OAuthClient.callback).font(.body.monospaced()).textSelection(.enabled)
                Text(client.provider == .gitlab ? "Permissions : read_user et write_repository" :
                        "Forgejo peut accorder tous les droits du compte. Préférez un jeton limité si nécessaire.")
                    .foregroundStyle(client.provider == .forgejo ? Palette.apricot : Palette.muted)
                Field(name: "Client ID public") { TextField("Ne collez jamais de secret", text: $clientID) }
                Text("GitGate gérera les dépôts HTTPS de ce serveur. Les accès existants restent dans Comptes.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(Palette.apricot) }
            HStack {
                Spacer()
                Button("Fermer") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Enregistrer") { save(client, for: server) }
                    .keyboardShortcut(.defaultAction).disabled(builtIn || server.isEmpty || clientID.isEmpty)
            }
        }
        .padding(24).frame(width: 490).fixedSize(horizontal: false, vertical: true)
        .onChange(of: server) {
            let existing = store.config.oauthClients?[server]
            clientID = existing?.id ?? ""
            provider = existing?.provider == .forgejo ? .forgejo : .gitlab
            error = nil
        }
    }

    private func save(_ value: OAuthClient?, for key: String) {
        do {
            try value?.validate(host: key)
            var draft = store.config
            var clients = draft.oauthClients ?? [:]
            clients[key] = value
            draft.oauthClients = clients.isEmpty ? nil : clients
            try store.commit(draft)
            if value != nil { dismiss() } else { host = "" }
        } catch { self.error = error.localizedDescription }
    }
}
