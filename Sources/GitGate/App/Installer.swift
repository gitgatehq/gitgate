import AppKit

/* A helper installed from a mounted image would stop working on eject.
   Handle this before the desktop app starts Sparkle or touches Git settings. */
@MainActor enum Installer {
    static func runIfNeeded() -> Bool {
        let source = Bundle.main.bundleURL
        guard source.pathExtension == "app",
              (try? source.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true else { return false }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        Task {
            app.activate()
            await offerInstall(from: source)
            app.terminate(nil)
        }
        app.run()
        return true
    }

    private static func offerInstall(from source: URL) async {
        let files = FileManager.default
        let destination = URL(filePath: "/Applications/GitGate.app")
        let personal = files.homeDirectoryForCurrentUser.appending(path: "Applications/GitGate.app")

        let alert = NSAlert()
        alert.icon = NSWorkspace.shared.icon(forFile: source.path)

        if let existing = [destination, personal].first(where: { files.fileExists(atPath: $0.path) }) {
            alert.messageText = "GitGate is already installed"
            alert.informativeText = "Open your installed copy and choose GitGate → Check for Updates…"
            alert.addButton(withTitle: "Show in Finder")
            alert.addButton(withTitle: "Quit")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([existing])
            }
            return
        }

        alert.messageText = "Move GitGate to Applications?"
        alert.informativeText = "GitGate will open from Applications so Git can use it after you eject the disk image."
        alert.addButton(withTitle: "Move to Applications")
        alert.addButton(withTitle: "Quit")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try files.copyItem(at: source, to: destination)
            let options = NSWorkspace.OpenConfiguration()
            options.createsNewApplicationInstance = true
            try await NSWorkspace.shared.openApplication(at: destination, configuration: options)
        } catch {
            let failure = NSAlert(error: error)
            failure.informativeText += "\n\nOpen Applications in Finder. If GitGate is missing, drag it there from the disk image."
            failure.runModal()
        }
    }
}
