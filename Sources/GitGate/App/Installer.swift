import AppKit

/* A helper installed from a mounted image would stop working on eject.
   Handle this before the desktop app starts Sparkle or touches Git settings. */
@MainActor enum Installer {
    private static let destination = URL(filePath: "/Applications/GitGate.app")
    private static let personal = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications/GitGate.app")

    private static var installations: [URL] {
        [destination, personal].filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static var duplicateWarning: String? {
        let copies = installations
        guard copies.count == 2, copies.contains(where: { $0.path == Bundle.main.bundlePath }),
              destination.resolvingSymlinksInPath().path != personal.resolvingSymlinksInPath().path else { return nil }

        return """
        GitGate est installé dans /Applications et ~/Applications.
        Cette copie s’exécute depuis \(Bundle.main.bundleURL.path).

        Déconnectez Git dans Réglages avant de supprimer une copie. Reconnectez Git depuis la copie conservée.
        """
    }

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
        let alert = NSAlert()
        alert.icon = NSWorkspace.shared.icon(forFile: source.path)

        if let existing = installations.first {
            alert.messageText = "GitGate est déjà installé"
            alert.informativeText = "Ouvrez la copie installée puis choisissez GitGate → Rechercher les mises à jour…"
            alert.addButton(withTitle: "Afficher dans le Finder")
            alert.addButton(withTitle: "Quitter")
            if alert.runModal() == .alertFirstButtonReturn {
                NSWorkspace.shared.activateFileViewerSelecting([existing])
            }
            return
        }

        alert.messageText = "Déplacer GitGate dans Applications ?"
        alert.informativeText = "GitGate s’ouvrira depuis Applications afin que Git puisse l’utiliser après l’éjection de l’image disque."
        alert.addButton(withTitle: "Déplacer dans Applications")
        alert.addButton(withTitle: "Quitter")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        do {
            try files.copyItem(at: source, to: destination)
            let options = NSWorkspace.OpenConfiguration()
            options.createsNewApplicationInstance = true
            try await NSWorkspace.shared.openApplication(at: destination, configuration: options)
        } catch {
            let failure = NSAlert(error: error)
            failure.informativeText += "\n\nOuvrez Applications dans le Finder. Si GitGate est absent, faites-le glisser depuis l’image disque."
            failure.runModal()
        }
    }
}
