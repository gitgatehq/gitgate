import SwiftUI
import Testing
@testable import GitGate

// Optional design review from the real SwiftUI views, with no screen recording or user content.
@Test(.enabled(if: ProcessInfo.processInfo.environment["GITGATE_PREVIEWS"] == "1"))
@MainActor func renderWorkspace() async throws {
    _ = NSApplication.shared
    let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: temp) }
    let git = Git(home: temp, globalFile: temp.appending(path: "global.gitconfig"))
    let workspace = Workspace(directory: temp, executable: "/GitGate", git: git)
    let store = Store(workspace: workspace)
    let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appending(path: "dist/Previews")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    func render<V: View>(_ view: V, as name: String, width: CGFloat = 520, height: CGFloat? = nil) async throws {
        let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
        let height = height ?? ceil(host.fittingSize.height)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: height),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.frame = NSRect(x: 0, y: 0, width: width, height: height)
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(130))
        host.layoutSubtreeIfNeeded()
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        try png.write(to: directory.appending(path: name + ".png"))
        window.contentView = nil
    }
    try await render(WorkspaceView(store: store), as: "Welcome", width: 1180, height: 742)
    try await render(TokenEditor(store: store, item: nil), as: "Token")
    try await render(SettingsView(store: store).background(Ink.panel), as: "Settings", width: 505, height: 445)
    let request = try #require(AccessRequest(Data("protocol=https\nhost=git.example.org:8443\npath=team/mobile/web.git\n\n".utf8)))
    try await render(TokenEditor(store: store, item: nil, request: request), as: "Clone")
    try populate(workspace)
    store.refresh()
    store.expanded = store.profiles.first?.id
    try #require(store.connected && store.error == nil)
    if ProcessInfo.processInfo.environment["GITGATE_KEYCHAIN_TEST"] == "1" {
        let fixture = KeychainFixture(host: "git.example.invalid")
        let target = try fixture.request()
        let removeAlex = try fixture.add("alex")
        defer { removeAlex() }
        func renderImport(_ name: String, count: Int) async throws {
            let matches = KeychainImport.matches(for: target, in: store.config)
            try #require(matches.count == count)
            // Show the provisioned app's controls even when SwiftPM runs without entitlements.
            let editor = TokenEditor(store: store, item: nil, request: target, matches: matches, supportsTouchID: true)
            try await render(editor, as: name)
        }
        try await renderImport("Import", count: 1)
        let removeSam = try fixture.add("sam")
        defer { removeSam() }
        try await renderImport("Accounts", count: 2)
    }
    try await render(GlobalEditor(store: store).background(Ink.panel), as: "Default", width: 520, height: 320)
    for tab in Tab.allCases {
        store.tab = tab
        // Keep the last visible card intact in the documentation screenshots.
        try await render(WorkspaceView(store: store), as: tab.rawValue, width: 1180,
                         height: tab == .identities ? 774 : 630)
    }
    store.tab = .access
    try await render(WorkspaceView(store: store), as: "Compact", width: 970, height: 610)
    try await render(IdentityEditor(store: store, item: store.config.identities.first).background(Ink.panel),
                     as: "Identity", width: 520, height: 550)
}

/* Screenshot metadata lives only in the temporary Git home. */
private func populate(_ workspace: Workspace) throws {
    let author = GitAuthor(name: "Alex Morgan", email: "alex@example.org")
    let team = try Scope("git.example.org/team")
    let mirror = try Scope("code.example.net/team")
    let studio = try Scope("code.example.net/studio")
    let personal = try Scope("git.example.org/alex")
    let profiles = [
        Identity(name: "Work", author: author.name, email: "alex@work.example", scopes: [team, mirror]),
        Identity(name: "Studio", author: author.name, email: "alex@studio.example", scopes: [studio]),
        Identity(name: "Personal", author: author.name, email: author.email, scopes: [personal])
    ]
    let now = Date()
    let items = [
        Credential(scope: team, repositories: [], account: "alex", expiry: now.addingTimeInterval(6 * 86400), biometric: true),
        Credential(scope: mirror, repositories: ["web", "api"], account: "alex", biometric: true),
        Credential(scope: studio, repositories: ["design"], account: "alex", expiry: now.addingTimeInterval(82 * 86400), biometric: false),
        Credential(scope: personal, repositories: ["dotfiles"], account: "alex", biometric: false)
    ]
    try workspace.save(Configuration(credentials: items, identities: profiles))
    try workspace.git.updateGlobal(author: author, include: workspace.includeURL)
    try workspace.git.connect(true, to: workspace.includeURL)
    for (item, seconds) in zip(items, [600.0, 1440, 7200, 86400]) {
        let names = item.repositories.isEmpty ? ["desktop", "docs", "cli"] : item.repositories
        let activity = Activity(lastRequest: now.addingTimeInterval(-seconds), repositories: names)
        try JSONEncoder().encode(activity).write(to: workspace.usage(item.id))
    }
}
