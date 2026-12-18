import SwiftUI

/* The helper has no running app or Dock icon. Its event loop exists only while
   the user is responding, so Git can continue the original command. */
@MainActor enum AccessWindow {
    static func show(workspace: Workspace, request: AccessRequest, item: Credential?) throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let store = Store(workspace: workspace, helper: true)
        guard store.connected,
              store.config.credential(for: request.target) == item else {
            throw GateError("Settings changed. Retry the Git command.")
        }
        let menu = NSMenu()
        let edit = NSMenu(title: "Edit")
        for (name, action, key) in [("Cut", #selector(NSText.cut(_:)), "x"),
                                    ("Copy", #selector(NSText.copy(_:)), "c"),
                                    ("Paste", #selector(NSText.paste(_:)), "v"),
                                    ("Select All", #selector(NSText.selectAll(_:)), "a")] {
            edit.addItem(withTitle: name, action: action, keyEquivalent: key)
        }
        let editItem = NSMenuItem()
        menu.addItem(editItem)
        editItem.submenu = edit
        app.mainMenu = menu

        var success = false
        let matches = KeychainImport.matches(for: request, in: store.config)
        let view = TokenEditor(store: store, item: item, request: request, matches: matches) { accepted in
            success = accepted
            app.stop(nil)
            // Wake the event loop when completion arrives on a URLSession callback.
            if let event = NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [],
                                              timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0) {
                app.postEvent(event, atStart: true)
            }
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.title = "GitGate"
        window.styleMask = [.titled]
        window.appearance = NSAppearance(named: .darkAqua)
        window.center()
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        app.run()
        window.orderOut(nil)
        guard success else { throw GateError("Authentication cancelled.") }
    }
}
