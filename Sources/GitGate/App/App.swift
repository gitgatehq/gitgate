import SwiftUI
import UserNotifications

@main
struct Main {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        if arguments.dropFirst().first == "--credential-helper" {
            if arguments.count == 3 { CredentialHelper.run(operation: arguments[2], workspace: .local) }
            return
        }
        if Installer.runIfNeeded() { return }
        GitGateApp.main()
    }
}

struct GitGateApp: App {
    @State private var store: Store
    private let updates = AppUpdates.shared

    init() {
        let state = Store()
        if let center = ExpiryAlerts.center {
            ExpiryAlerts.shared.store = state
            center.delegate = ExpiryAlerts.shared
        }
        _store = State(initialValue: state)
    }

    var body: some Scene {
        Window("GitGate", id: "workspace") {
            WorkspaceView(store: store)
                .frame(minWidth: 970, minHeight: 610)
        }
        .defaultSize(width: 1180, height: 742)
        .windowResizability(.contentMinSize)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .appInfo) {
                if let updates { CheckForUpdates(updates: updates) }
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { store.editor = .settings }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("Refresh") { store.refresh() }.keyboardShortcut("r")
                    .disabled(store.editor != nil)
                Divider()
                ForEach(Array(Tab.allCases.enumerated()), id: \.offset) { index, tab in
                    Button(tab.rawValue) { store.tab = tab }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
        MenuBarExtra {
            QuickMenu(store: store)
        } label: {
            Image(nsImage: GateMark.menuIcon).accessibilityLabel("GitGate")
        }
    }
}

private struct QuickMenu: View {
    let store: Store
    @Environment(\.openWindow) private var open

    var body: some View {
        Text(store.connected ? "GitGate · Connected" : "GitGate · Inactive")
        ForEach(store.config.credentials.filter { ($0.expiry ?? .distantFuture).timeIntervalSinceNow < 7 * 86400 }) { item in
            Text("\(item.label) · \(item.expired ? "Expired" : "Expires soon")")
        }
        Divider()
        ForEach(Tab.allCases, id: \.self) { tab in
            Button {
                store.tab = tab
                open(id: "workspace")
                NSApp.activate(ignoringOtherApps: true)
            } label: { Label(tab.rawValue, systemImage: tab.icon) }
        }
        Divider()
        if let updates = AppUpdates.shared { CheckForUpdates(updates: updates) }
        Button("Quit GitGate") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}
