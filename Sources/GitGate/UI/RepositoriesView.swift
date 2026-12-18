import SwiftUI

struct RepositoriesView: View {
    @Bindable var store: Store

    var body: some View {
        if store.failures > 0 {
            Label("\(store.failures) locations could not be read. Check access in Settings.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Ink.amber)
        }
        if store.config.folders.isEmpty {
            EmptyState(icon: "folder", title: "Find your Git repositories",
                       detail: "Add a project folder or its parent. GitGate reads Git settings locally and leaves your files untouched.")
        } else {
            HStack(spacing: 12) {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                    TextField("Search repositories…", text: $store.search).textFieldStyle(.plain)
                    if !store.search.isEmpty {
                        Button { store.search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, 12).frame(maxWidth: 425).frame(height: 38).panel()
                Spacer()
                Menu {
                    Button("All statuses") { store.status = nil }
                    Divider()
                    ForEach(RepoStatus.allCases, id: \.self) { status in
                        Button(status.rawValue) { store.status = status }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal.decrease")
                        Text(store.status?.rawValue ?? "All statuses")
                        Image(systemName: "chevron.down").font(.caption)
                    }.padding(.horizontal, 12).frame(height: 38).panel()
                }.buttonStyle(.plain).menuIndicator(.hidden)
            }

            let rows = store.visibleRepos
            VStack(spacing: 0) {
                HStack(spacing: 16) {
                    Text("Repository").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Commit email").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Credential").frame(width: 120, alignment: .leading)
                    Text("Status").frame(width: 138, alignment: .leading)
                }.tableHeader()
                if rows.isEmpty {
                    Hairline()
                    Text(store.scanning ? "Scanning…" : "No matching repositories")
                        .foregroundStyle(Ink.muted).padding(35)
                }
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        Hairline()
                        Button { store.editor = .repository(row) } label: {
                            contents(row).padding(.horizontal, 19).frame(height: 68).hovering()
                        }.buttonStyle(.plain)
                    }
                }
            }.panel()
            let count = Set(rows.map(\.directory)).count
            Text("\(count) \(count == 1 ? "repository" : "repositories")")
                .font(.system(size: 13)).foregroundStyle(Ink.muted)
        }
    }

    private func contents(_ row: Repository) -> some View {
        let status = row.status(store.config, connected: store.connected)
        let token = row.target.flatMap(store.config.credential)
        return HStack(spacing: 16) {
            HStack(spacing: 13) {
                if row.target != nil { ServerMark(size: 19) }
                else { Image(systemName: "folder").frame(width: 21).foregroundStyle(Ink.muted) }
                TitleRow(name: row.name, subtitle: row.location)
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(row.email.isEmpty ? "—" : row.email).truncationMode(.middle).help(row.email)
                .frame(maxWidth: .infinity, alignment: .leading)
            Group {
                if let token { TitleRow(name: token.label, subtitle: "@" + token.account) }
                else { Text("—").foregroundStyle(Ink.muted) }
            }.frame(width: 120, alignment: .leading)
            HStack(spacing: 7) {
                if status.warning { Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.amber) }
                else if status == .matched { Image(systemName: "checkmark").foregroundStyle(Ink.mint) }
                Text(status.rawValue).foregroundStyle(status.warning ? Ink.amber : Ink.muted)
                Spacer(minLength: 2)
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(Ink.muted)
            }.font(.system(size: 13)).frame(width: 138)
        }.lineLimit(1)
    }
}

struct RepoDetails: View {
    let store: Store
    let row: Repository
    @Environment(\.dismiss) private var dismiss
    @State private var confirm = false
    @State private var error: String?

    var body: some View {
        let profile = row.target.flatMap { store.config.identity(for: $0.scope) }
        let item = row.target.flatMap(store.config.credential)
        VStack(alignment: .leading, spacing: 18) {
            Text(row.name).font(.title2.bold())
            Text(row.directory.path).foregroundStyle(Ink.muted).textSelection(.enabled)
            Hairline()
            value("Remote", row.remote ?? "None")
            value("Push destination", row.target?.path ?? "Unmanaged")
            value("Protocol", row.target.map { $0.ssh ? "SSH" : "HTTPS" } ?? "—")
            value("Credential rule", item.map { $0.label + " · @" + $0.account } ?? "None")
            Hairline()
            value("Git name", row.author)
            value("Git email", row.email)
            if let profile {
                value("Profile", profile.name)
                value("Profile email", profile.email)
                if store.connected && !row.conflictingProfiles && !row.email.isEmpty && profile.email != row.email {
                    Button("Remove local email override…") { confirm = true }
                        .buttonStyle(.plain).foregroundStyle(Ink.mint)
                        .confirmationDialog("Remove \(row.email) from this repository’s local Git config?",
                                            isPresented: $confirm, titleVisibility: .visible) {
                            Button("Remove local override") {
                                do { try store.useProfileEmail(row, profile: profile); dismiss() }
                                catch { self.error = error.localizedDescription }
                            }
                        } message: { Text("Future commits will inherit the configured Git email. Existing commits stay unchanged.") }
                }
            }
            if let error { Text(error).foregroundStyle(Ink.amber) }
            if row.conflictingProfiles {
                Text("Multiple remotes match different profiles. Check the effective Git name and email before committing.")
                    .foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true)
            }
            Text("GitGate shows the matching rule. Repository settings and other Git clients can override it.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Ink.muted)
            HStack {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([row.directory]) }
                    .buttonStyle(ActionStyle())
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.padding(26).frame(width: 525)
    }

    private func value(_ label: String, _ text: String) -> some View {
        LabeledContent(label) { Text(text.isEmpty ? "Not set" : text).textSelection(.enabled) }
    }
}
