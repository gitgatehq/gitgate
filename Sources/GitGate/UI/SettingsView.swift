import SwiftUI

enum SettingsSection {
    case general, security, about
}

struct SettingsView: View {
    @Bindable var store: Store
    @AppStorage("disableExpiryAlerts") private var disabled = false
    @State private var error: String?
    @State private var orphan: Destination?
    @State private var pending: Set<Integration>?
    @State private var editingServers = false
    @State private var editingGlobal = false
    @State private var testing = false
    @State private var verified = false

    var body: some View {
        TabView(selection: $store.settingsSection) {
            Form {
                Section {
                    IntegrationChoices(store: store, selected: store.integrations, change: select)
                }
                Button("Connexion par navigateur…") { editingServers = true }
                Button("Identité Git globale…") { editingGlobal = true }
                if !store.gitReady {
                    Text("Installez Git 2.54 ou ultérieur et rouvrez GitGate.").foregroundStyle(.orange)
                }
                if store.needsReconnect {
                    Button("Reconnecter Git à cette copie de GitGate") { perform { try store.reconnect() } }
                }
                if store.connected { Button("Tout déconnecter") { select([]) } }
                Section("Dossiers suivis") { folders }
            }.tabItem { Label("Général", systemImage: "gearshape") }.tag(SettingsSection.general)
            Form {
                Section { security }
                Toggle("Alertes d’expiration des jetons", isOn: Binding(get: { !disabled }, set: { enabled in
                    disabled = !enabled
                    for item in store.config.credentials {
                        if enabled { Task { await ExpiryAlerts.schedule(item) } }
                        else { ExpiryAlerts.cancel(item) }
                    }
                })).toggleStyle(.switch)
                Text("Rappel sept jours avant l’expiration, si la date est connue.")
                    .foregroundStyle(.secondary)
            }.tabItem { Label("Sécurité", systemImage: "lock") }.tag(SettingsSection.security)
            Form {
                LabeledContent("GitGate", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "Version locale")
                LabeledContent("Git " + (store.gitVersion ?? "indisponible"), value: store.workspace.git.executable)
                    .textSelection(.enabled)
                if let updates = AppUpdates.shared { UpdateSettings(updates: updates) }
                else { Text("Les mises à jour automatiques sont disponibles dans la version distribuée.").foregroundStyle(.secondary) }
            }.tabItem { Label("À propos", systemImage: "info.circle") }.tag(SettingsSection.about)
        }
        .formStyle(.grouped).tint(Palette.adaptiveMint).frame(width: 615, height: 440)
        .sheet(isPresented: Binding(get: { orphan != nil }, set: { if !$0 { orphan = nil } })) {
            if let orphan { PushRuleEditor(store: store, target: orphan) }
        }
        .sheet(isPresented: $editingServers) { OAuthSettings(store: store) }
        .sheet(isPresented: $editingGlobal) { GlobalEditor(store: store) }
        .confirmationDialog("Suspendre la protection des pushs pour tous les dépôts de ce Mac ?", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { next in
            Button(next.isEmpty ? "Tout déconnecter" : "Suspendre la protection", role: .destructive) {
                perform { try store.activate(next) }
            }
        } message: { _ in Text("Les pushs seront libres. Vos règles seront conservées.") }
        .alert("GitGate", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK") { error = nil }
        } message: { Text(error ?? "") }
    }

    private func select(_ next: Set<Integration>) {
        if store.enabled(.push), store.config.hasPushRules, !next.contains(.push) { pending = next }
        else { perform { try store.activate(next) } }
    }

    @ViewBuilder private var security: some View {
        HStack {
            Label("Touch ID pour les pushs", systemImage: "touchid").fontWeight(.semibold)
            Spacer()
            if Keychain.hasAppIdentity {
                Button(verified ? "Touch ID vérifié" : "Tester Touch ID") {
                    Task { await testTouchID() }
                }.disabled(testing)
            }
        }
        Text("Dans Projets, choisissez Touch ID pour les branches à protéger. GitGate envoie les données directement au serveur HTTPS sans transmettre le jeton à Git.")
            .foregroundStyle(Color.secondary)
    }

    @ViewBuilder private var folders: some View {
        let local = Set(store.repositories.compactMap { $0.target?.path })
        ForEach(store.config.pushRules.keys.sorted().filter { !local.contains($0) }, id: \.self) { path in
            if let target = Destination(remote: "https://" + path) {
                Button("Règles hors dossier · " + path) { orphan = target }
            }
        }
        if store.config.folders.isEmpty { Text("Aucun dossier").foregroundStyle(Color.secondary) }
        else {
            ScrollView {
                ForEach(store.config.folders, id: \.self) { path in
                    HStack {
                        Text(path).truncationMode(.middle).lineLimit(1).help(path)
                        Spacer()
                        Button {
                            var update = store.config
                            update.folders.removeAll { $0 == path }
                            update.styles.removeValue(forKey: path)
                            perform { try store.commit(update) }
                        } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("Retirer ce dossier")
                    }.padding(.vertical, 4)
                }
            }.frame(maxHeight: 125)
        }
    }

    private func testTouchID() async {
        testing = true
        verified = false
        error = nil
        defer { testing = false }
        do {
            try await Task.detached { try PushGuard.authenticate("Tester Touch ID") }.value
            verified = true
        } catch { self.error = error.localizedDescription }
    }

    private func perform(_ work: () throws -> Void) {
        error = nil
        do { try work() } catch { self.error = error.localizedDescription }
    }
}

private struct UpdateSettings: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var updates: AppUpdates

    var body: some View {
        HStack {
            Toggle("Rechercher automatiquement les mises à jour", isOn: Binding(
                get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) }
            )).toggleStyle(.switch)
            Spacer()
            Button("Rechercher les mises à jour…") {
                dismiss()
                updates.check()
            }.disabled(!updates.canCheck)
        }
    }
}

struct IntegrationChoices: View {
    let store: Store
    let selected: Set<Integration>
    let change: (Set<Integration>) -> Void

    var body: some View {
        Group {
            feature(.https, "Authentification HTTPS", "key",
                    "Utiliser GitGate pour les dépôts couverts. Ajoutez ~/.local/bin au PATH de Git.")
            feature(.push, "Approbation des pushs", "checkmark.shield", pushDescription)
        }
        .toggleStyle(.switch).controlSize(.regular)
    }

    private var pushDescription: String {
        if store.config.hasPushRules { return "Appliquer les règles enregistrées sur ce Mac." }
        return "Choisissez les branches à protéger dans Projets."
    }

    private func feature(_ feature: Integration, _ title: String, _ symbol: String, _ detail: String) -> some View {
        let on = selected.contains(feature)
        return Toggle(isOn: Binding(get: { on }, set: { enabled in
            change(enabled ? selected.union([feature]) : selected.subtracting([feature]))
        })) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol).font(.title3).foregroundStyle(Palette.adaptiveMint).frame(width: 22)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.disabled(!on && !store.gitReady)
    }
}
