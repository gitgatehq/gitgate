import SwiftUI

private struct EditorSheet<Content: View>: View {
    let title: String
    let action: String
    var save: () throws -> Void
    @ViewBuilder let content: () -> Content
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text(title).font(.system(size: 23, weight: .semibold)).tracking(-0.5)
            content()
            if let error { Text(error).foregroundStyle(Ink.amber).fixedSize(horizontal: false, vertical: true) }
            Hairline()
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel") { dismiss() }.buttonStyle(ActionStyle()).keyboardShortcut(.cancelAction)
                Button(action) {
                    do { try save(); dismiss() } catch { self.error = error.localizedDescription }
                }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }.font(.system(size: 14)).padding(26).frame(width: 520).controlSize(.large)
    }
}

private struct InputSurface: ViewModifier {
    @FocusState private var active: Bool
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).focused($active)
            .padding(.horizontal, 11).frame(height: 36)
            .background(Ink.canvas, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(active ? Ink.mint : Ink.outline))
    }
}

struct Field<Content: View>: View {
    let name: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
            content().modifier(InputSurface())
        }
    }
}

struct GlobalEditor: View {
    let store: Store
    @State private var author: GitAuthor

    init(store: Store) {
        self.store = store
        _author = State(initialValue: store.global)
    }

    var body: some View {
        EditorSheet(title: "Default identity", action: "Save identity", save: {
            try store.saveGlobal(author)
        }) {
            Field(name: "Git name") { TextField("Commit author", text: $author.name) }
            Field(name: "Git email") { TextField("dev@example.org", text: $author.email) }
            Text("Updates user.name and user.email in your global Git config, even when GitGate is disconnected. Organization profiles and local settings still take precedence.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Ink.muted)
        }
    }
}

struct IdentityEditor: View {
    let store: Store
    let item: Identity?
    @State private var profile: Identity
    @State private var paths: [String]
    @State private var confirm = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(store: Store, item: Identity?) {
        self.store = store
        self.item = item
        _profile = State(initialValue: item ?? Identity(name: "", author: "", email: "", scopes: []))
        let matches = Set(store.credentials.map(\.scope))
        let suggested = !store.filter.isEmpty && matches.count == 1 ? matches.first?.path : nil
        _paths = State(initialValue: item?.scopes.map(\.path) ?? [suggested ?? ""])
    }

    var body: some View {
        EditorSheet(title: item == nil ? "Add identity" : "Edit identity", action: "Save identity", save: save) {
            Field(name: "Profile name") { TextField("Work", text: $profile.name) }
            Field(name: "Git name") { TextField("Commit author", text: $profile.author) }
            Field(name: "Git email") { TextField("dev@example.org", text: $profile.email) }
            HStack {
                Text("Match server and group").fontWeight(.medium)
                Spacer()
                Button { paths.append("") } label: { Image(systemName: "plus") }.help("Add organization")
            }
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(paths.indices, id: \.self) { i in
                        HStack {
                            TextField("git.example.org/team", text: $paths[i]).modifier(InputSurface())
                            if paths.count > 1 {
                                Button { paths.remove(at: i) } label: { Image(systemName: "minus") }
                            }
                        }
                    }
                }
            }.frame(height: min(CGFloat(paths.count) * 44, 136)).scrollBounceBehavior(.basedOnSize)
            Text("Git applies this profile to matching remote URLs for future commits. Local overrides take precedence.")
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            if let item {
                Button("Remove identity…", role: .destructive) { confirm = true }.buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .confirmationDialog("Remove this profile and its automatic matches?", isPresented: $confirm,
                                        titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            var update = store.config
                            update.identities.removeAll { $0.id == item.id }
                            do { try store.commit(update); dismiss() } catch { self.error = error.localizedDescription }
                        }
                    }
            }
            if let error { Text(error).foregroundStyle(Ink.amber) }
        }
    }

    private func save() throws {
        profile.scopes = try paths.map(Scope.init)
        try store.save(profile)
    }
}
