import SwiftUI
import UserNotifications

@main
struct Main {
    @MainActor static func main() {
        let arguments = CommandLine.arguments
        let command = arguments.dropFirst().first
        if command == "--pre-push" { exit(PushGuard.run(arguments, workspace: .local)) }
        if command == "--remote" {
            do {
                guard arguments.count == 4 else { throw GateError("Destination Git manquante.") }
                try RemoteTransport.run(arguments[3], workspace: .local)
                return
            } catch {
                FileHandle.standardError.write(Data("GitGate: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        if command?.hasPrefix("--") == true { exit(1) }
        if Installer.runIfNeeded() { return }
        GitGateApp.main()
    }
}

struct GitGateApp: App {
    @State private var store: Store
    private let updates = AppUpdates.shared

    init() {
        let state = Store()
        if state.error == nil { state.error = Installer.duplicateWarning }
        if let center = ExpiryAlerts.center {
            ExpiryAlerts.shared.store = state
            center.delegate = ExpiryAlerts.shared
        }
        _store = State(initialValue: state)
    }

    var body: some Scene {
        Window("GitGate", id: "workspace") {
            WorkspaceView(store: store)
                .preferredColorScheme(.dark)
                .alert("GitGate", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                    Button("OK") { store.error = nil }
                } message: { Text(store.error ?? "") }
        }
        .defaultSize(width: 1000, height: 630)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(after: .appInfo) {
                if let updates { CheckForUpdates(updates: updates) }
            }
            CommandGroup(replacing: .newItem) {
                Button("Actualiser") { store.refresh() }.keyboardShortcut("r")
                    .disabled(store.editor != nil)
                Divider()
                ForEach(Array(Tab.allCases.enumerated()), id: \.offset) { index, tab in
                    Button(tab.rawValue) { store.tab = tab }
                        .keyboardShortcut(KeyEquivalent(Character(String(index + 1))))
                }
            }
        }
        Settings { SettingsView(store: store).preferredColorScheme(.dark) }
        MenuBarExtra {
            QuickMenu(store: store)
        } label: {
            Image(nsImage: GateMark.menuIcon).accessibilityLabel("GitGate")
        }
        .menuBarExtraStyle(.window)
    }
}
