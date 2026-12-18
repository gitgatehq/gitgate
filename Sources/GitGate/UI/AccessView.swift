import SwiftUI

struct AccessView: View {
    let store: Store
    @State private var expanded: UUID?
    @State private var showFolders = false
    @State private var deleting: Credential?

    var body: some View {
        if !store.connected { welcome }
        if store.credentials.isEmpty && store.connected {
            EmptyState(icon: "terminal", title: store.filter.isEmpty ? "Ready for your first clone" : "No matching access",
                       detail: "Use Git as usual. When a private HTTPS repository needs a token, GitGate will ask for it.")
        }
        let groups = Dictionary(grouping: store.credentials, by: \.scope.host)
        ForEach(groups.keys.sorted(), id: \.self) { host in
            if let items = groups[host] {
                VStack(spacing: 0) {
                    HStack(spacing: 12) {
                        ServerMark(size: 17)
                        Text(host).frame(maxWidth: .infinity, alignment: .leading).lineLimit(1)
                        Text("Last request").frame(width: 122, alignment: .leading)
                        Text("Expires").frame(width: 126, alignment: .leading)
                        Color.clear.frame(width: 20)
                    }.tableHeader()
                    ForEach(items) { item in
                        Hairline()
                        row(item)
                    }
                }.panel()
            }
        }
        if store.connected || !store.config.folders.isEmpty {
            DisclosureGroup("Local repositories", isExpanded: $showFolders) {
                VStack(alignment: .leading, spacing: 15) {
                    Button { store.chooseFolder() } label: { Label("Add folder", systemImage: "folder.badge.plus") }
                        .buttonStyle(ActionStyle())
                    RepositoriesView(store: store)
                }.padding(.top, 14)
            }.foregroundStyle(Ink.muted)
        }
    }

    private var welcome: some View {
        VStack(spacing: 16) {
            GateMark().fill(Ink.mint, style: FillStyle(eoFill: true)).frame(width: 49, height: 49)
                .padding(.bottom, 7)
            Text("Connect Git on this Mac").font(.system(size: 24, weight: .semibold)).tracking(-0.5)
            Text("Clone, pull and push as usual. GitGate will ask for a token when needed and save it in your Mac’s Keychain.")
                .frame(maxWidth: 405).foregroundStyle(Ink.muted).lineSpacing(3)
            Button("Enable GitGate") {
                do { try store.connect(true) } catch { store.error = error.localizedDescription }
            }.buttonStyle(ActionStyle(primary: true))
            Text("Replaces your Git HTTPS helper for all servers until you disconnect. SSH stays unchanged.")
                .font(.system(size: 13)).foregroundStyle(Ink.muted).frame(maxWidth: 485)
        }.multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 47).frame(maxWidth: .infinity).panel()
    }

    @ViewBuilder private func row(_ item: Credential) -> some View {
        let activity = store.activity[item.id] ?? Activity()
        let names = Set(activity.repositories + item.repositories).sorted()
        let destination = item.repositories.isEmpty ? "All repositories" :
            "\(names.count) selected \(names.count == 1 ? "repository" : "repositories")"
        Button {
            expanded = expanded == item.id ? nil : item.id
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.biometric ? "touchid" : "key")
                    .foregroundStyle(item.biometric ? Ink.mint : Ink.muted).font(.system(size: 18))
                    .frame(width: 24)
                TitleRow(name: item.label, subtitle: "\(item.account)  ·  \(destination)")
                if !activity.rejected.isEmpty {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.amber).help("Check repository access")
                }
                Group {
                    if let time = activity.lastRequest {
                        Text(time, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    } else { Text("—").foregroundStyle(Ink.muted) }
                }.frame(width: 122, alignment: .leading)
                expiry(item).frame(width: 126, alignment: .leading)
                Image(systemName: expanded == item.id ? "chevron.up" : "chevron.down")
                    .foregroundStyle(Ink.muted).frame(width: 20)
            }.lineLimit(1).padding(.horizontal, 19).frame(height: 75).hovering()
        }.buttonStyle(.plain)
        if expanded == item.id {
            VStack(alignment: .leading, spacing: 13) {
                if !names.isEmpty {
                    LabeledContent(item.repositories.isEmpty ? "Recently requested" : "Repositories") {
                        Text(names.joined(separator: ", ")).textSelection(.enabled).multilineTextAlignment(.trailing)
                    }
                }
                if !activity.rejected.isEmpty {
                    Text("Access rejected for " + activity.rejected.sorted().joined(separator: ", ")).foregroundStyle(Ink.amber)
                }
                if let permissions = item.permissions { LabeledContent("Token scopes", value: permissions) }
                if let date = item.expiry { LabeledContent("Expiration", value: date.formatted()) }
                HStack {
                    Button("Remove…") { deleting = item }.buttonStyle(.plain).foregroundStyle(.red)
                        .confirmationDialog("Remove this token from GitGate and Keychain?", isPresented: Binding(
                            get: { deleting?.id == item.id }, set: { if !$0 { deleting = nil } }
                        ), titleVisibility: .visible) {
                            Button("Remove token", role: .destructive) {
                                do { try store.remove(item) } catch { store.error = error.localizedDescription }
                            }
                        } message: { Text("This leaves the token active on \(item.scope.host).") }
                    Spacer()
                    Button("Replace token") { store.editor = .token(item) }.buttonStyle(ActionStyle())
                }
            }.padding(.horizontal, 20).padding(.bottom, 17)
        }
    }

    @ViewBuilder private func expiry(_ item: Credential) -> some View {
        if let date = item.expiry {
            if item.expired { Text("Expired").foregroundStyle(.red) }
            else if date.timeIntervalSinceNow < 14 * 86400 {
                Text(date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                    .foregroundStyle(Ink.amber).help(date.formatted())
            } else { Text(date.formatted(date: .abbreviated, time: .omitted)) }
        } else { Text("Unknown").foregroundStyle(Ink.muted) }
    }
}
