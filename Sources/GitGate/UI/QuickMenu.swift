import SwiftUI

struct QuickMenu: View {
    let store: Store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    private var status: String {
        if store.needsReconnect { return "À reconnecter" }
        return store.connected ? "Connecté" : "Inactif"
    }

    private func showWorkspace(_ tab: Tab? = nil, token: UUID? = nil) {
        if store.editor == nil {
            if let tab { store.tab = tab }
            if let token { store.openToken = token }
        }
        NSApp.activate()
        openWindow(id: "workspace")
    }

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 7) {
                GateMark.logo.frame(width: 19, height: 19)
                Text("GitGate").font(.system(size: 16, weight: .semibold))
                Spacer()
                Circle().fill(store.needsReconnect ? Palette.apricot : store.connected ? Palette.mint : Palette.muted)
                    .frame(width: 6, height: 6)
                Text(status).font(.callout).foregroundStyle(Palette.muted)
            }

            Button { showWorkspace() } label: {
                HStack {
                    Text("Ouvrir GitGate").fontWeight(.semibold)
                    Spacer()
                    Image(systemName: "arrow.up.forward").fontWeight(.medium)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 12).frame(height: 34)
                .background(.white, in: .rect(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)

            VStack(spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { tab in
                    Button { showWorkspace(tab) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: tab.icon).frame(width: 16)
                                .foregroundStyle(tab == .projects ? Palette.lilac : Palette.sky)
                            Text(tab.rawValue)
                            Spacer()
                            Text((tab == .projects ? store.repositories.count : store.config.credentials.count).formatted())
                                .monospacedDigit().foregroundStyle(Palette.muted)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 7).frame(height: 30).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                ForEach(store.config.credentials.filter { ($0.expiry ?? .distantFuture).timeIntervalSinceNow < 7 * 86400 }) { item in
                    Button { showWorkspace(.tokens, token: item.id) } label: {
                        Label("\(item.displayName) · \(item.expired ? "Expiré" : "Expire bientôt")", systemImage: "clock")
                            .font(.callout).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(Palette.apricot).frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }.buttonStyle(.plain)
                }
            }
            .disabled(store.editor != nil)

            Divider()
            HStack {
                Button {
                    NSApp.activate()
                    openSettings()
                } label: { Label("Réglages", systemImage: "gearshape") }
                Spacer()
                if let updates = AppUpdates.shared {
                    Button { updates.check() } label: {
                        Label("Rechercher les mises à jour", systemImage: "arrow.triangle.2.circlepath")
                            .labelStyle(.iconOnly)
                    }.help("Rechercher les mises à jour…").disabled(!updates.canCheck)
                }
                Button { NSApp.terminate(nil) } label: {
                    Label("Quitter", systemImage: "power")
                }.keyboardShortcut("q").help("Quitter GitGate")
            }
            .buttonStyle(.plain).foregroundStyle(Palette.muted).font(.callout)
        }
        .padding(16).frame(width: 286)
        .background(Palette.canvas)
        .preferredColorScheme(.dark)
    }
}
