import SwiftUI

struct SettingsView: View {
    let store: Store
    @State private var error: String?
    @State private var testing = false
    @State private var verified = false
    @AppStorage("preferTouchID") private var preferTouchID = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Settings").font(.system(size: 23, weight: .semibold))
            HStack {
                Label {
                    Text("Git integration").fontWeight(.semibold)
                } icon: {
                    Image(nsImage: GateMark.menuIcon)
                }
                Spacer()
                Button(store.connected ? "Disconnect" : "Enable GitGate") {
                    perform { try store.connect(!store.connected) }
                }.buttonStyle(ActionStyle(primary: !store.connected))
            }
            Text("GitGate replaces inherited Git HTTPS helpers on this Mac. Review each new destination before saving a token. Disconnect to restore your previous helpers or before moving the app.")
                .foregroundStyle(Ink.muted)
            Hairline()
            HStack {
                Toggle("Touch ID for new tokens", isOn: $preferTouchID)
                    .toggleStyle(.switch).disabled(!Keychain.hasAppIdentity)
                Spacer()
                if Keychain.hasAppIdentity {
                    Button(verified ? "Touch ID verified" : "Test Touch ID") {
                        Task { await testTouchID() }
                    }.buttonStyle(ActionStyle()).disabled(testing)
                }
            }
            Text(Keychain.hasAppIdentity ? "Local apps can request tokens through Git. Touch ID protects retrieval." :
                    "Touch ID needs a provisioned build. Local apps can request unprotected tokens through Git.")
                .foregroundStyle(Ink.muted)
            if let updates = AppUpdates.shared {
                Hairline()
                UpdateSettings(updates: updates)
            }
            Hairline()
            Text("Scanned folders").fontWeight(.semibold)
            if store.config.folders.isEmpty { Text("No folders selected").foregroundStyle(Ink.muted) }
            else {
                ScrollView {
                    ForEach(store.config.folders, id: \.self) { path in
                        HStack {
                            Text(path).truncationMode(.middle).lineLimit(1).help(path)
                            Spacer()
                            Button {
                                var update = store.config
                                update.folders.removeAll { $0 == path }
                                perform { try store.commit(update) }
                            } label: { Image(systemName: "minus.circle") }.buttonStyle(.plain).help("Stop scanning")
                        }.padding(.vertical, 4)
                    }
                }.frame(maxHeight: 125)
            }
            Hairline()
            if let error { Text(error).foregroundStyle(Ink.amber) }
            Button("Done") { dismiss() }
                .buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }.fixedSize(horizontal: false, vertical: true).font(.system(size: 14)).lineSpacing(3)
            .padding(26).frame(width: 505)
    }

    private func testTouchID() async {
        testing = true
        verified = false
        error = nil
        defer { testing = false }
        do {
            try await Task.detached { try Keychain.testTouchID() }.value
            verified = true
        } catch { self.error = error.localizedDescription }
    }

    private func perform(_ work: () throws -> Void) {
        error = nil
        do { try work() } catch { self.error = error.localizedDescription }
    }
}

private struct UpdateSettings: View {
    @ObservedObject var updates: AppUpdates

    var body: some View {
        HStack {
            Toggle("Automatically check for updates", isOn: Binding(
                get: { updates.automaticChecks }, set: { updates.setAutomaticChecks($0) }
            )).toggleStyle(.switch)
            Spacer()
            CheckForUpdates(updates: updates).buttonStyle(ActionStyle())
        }
    }
}
