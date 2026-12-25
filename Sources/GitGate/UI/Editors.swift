import SwiftUI

struct EditorSheet<Content: View>: View {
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
            if let error { Text(error).foregroundStyle(Color.orange).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack(spacing: 10) {
                Spacer()
                Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(action) {
                    do { try save(); dismiss() } catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }.font(.system(size: 14)).padding(26).frame(width: 520).controlSize(.large)
    }
}

struct Field<Content: View>: View {
    let name: String
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.secondary)
            content().textFieldStyle(.roundedBorder)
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
        EditorSheet(title: "Identité Git globale", action: "Enregistrer", save: {
            try store.saveGlobal(author)
        }) {
            Field(name: "Nom Git") { TextField("Nom complet", text: $author.name) }
            Field(name: "E-mail Git") { TextField("dev@example.org", text: $author.email) }
            Text("Cette identité s’applique aux dépôts sans identité spécifique.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(Color.secondary)
        }
    }
}

struct AuthorEditor: View {
    let store: Store
    let row: Repository
    @State private var author: GitAuthor

    @State private var inherited: Bool

    init(store: Store, row: Repository) {
        self.store = store
        self.row = row
        _inherited = State(initialValue: !row.localIdentity && !row.author.isEmpty)
        _author = State(initialValue: GitAuthor(name: row.author, email: row.email))
    }

    var body: some View {
        EditorSheet(title: "Identité de commit", action: "Enregistrer", save: {
            if !inherited || row.localIdentity {
                try store.saveAuthor(inherited ? nil : author, for: row)
            }
        }) {
            Text(row.shortPath).foregroundStyle(Palette.muted)
            Picker("Identité", selection: $inherited) {
                Text("Utiliser l’identité globale").tag(true)
                Text("Définir une identité pour ce dépôt").tag(false)
            }.pickerStyle(.radioGroup).labelsHidden()
            if inherited {
                TitleRow(name: store.global.name.isEmpty ? "Identité globale non définie" : store.global.name,
                         subtitle: store.global.email)
            } else {
                Field(name: "Nom") { TextField("Nom complet", text: $author.name) }
                Field(name: "E-mail") { TextField("dev@example.org", text: $author.email) }
            }
            Text("Ce choix s’applique aussi aux arbres de travail du dépôt.").foregroundStyle(.secondary)
        }
    }
}

extension ProjectStyle {
    static let colors: [String: Color] = ["lilac": Palette.lilac, "sky": Palette.sky, "mint": Palette.mint,
                                          "apricot": Palette.apricot, "rose": .pink, "gray": Palette.muted]
    var color: Color { Self.colors[tint] ?? Palette.lilac }
}

/*
 * Project configuration
 */
struct ProjectEditor: View {
    let store: Store
    let row: Repository
    let adding: Bool
    @State private var style: ProjectStyle
    @State private var setupError: String?
    @State private var name: String

    init(store: Store, row: Repository, adding: Bool = false) {
        self.store = store
        self.row = row
        self.adding = adding
        let current = store.style(for: row)
        _style = State(initialValue: current)
        _name = State(initialValue: current.name ?? row.title)
    }

    var body: some View {
        EditorSheet(title: adding ? "Ajouter un projet" : "Modifier le projet",
                    action: adding ? "Ajouter" : "Enregistrer", save: save) {
            HStack(spacing: 14) {
                Image(systemName: style.symbol).font(.title2).foregroundStyle(style.color)
                    .frame(width: 46, height: 46).background(style.color.opacity(0.13), in: .rect(cornerRadius: 12))
                VStack(alignment: .leading) {
                    TextField("Nom du projet", text: $name).textFieldStyle(.roundedBorder)
                    Text(row.shortPath).foregroundStyle(.secondary).font(.callout)
                        .lineLimit(1).truncationMode(.middle).help(row.directory.path)
                }
            }
            HStack {
                ForEach(["folder", "square.3.layers.3d", "server.rack", "cpu", "curlybraces",
                         "terminal", "globe", "shippingbox", "iphone"], id: \.self) { symbol in
                    Button { style.symbol = symbol } label: {
                        Image(systemName: symbol).frame(width: 40, height: 36)
                            .foregroundStyle(style.symbol == symbol ? style.color : Palette.muted)
                            .background(style.symbol == symbol ? style.color.opacity(0.14) : .clear, in: .rect(cornerRadius: 9))
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 14) {
                ForEach(ProjectStyle.colors.keys.sorted(), id: \.self) { tint in
                    Button { style.tint = tint } label: {
                        Circle().fill(ProjectStyle.colors[tint] ?? .gray).frame(width: 22, height: 22)
                            .overlay { if style.tint == tint { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(.black) } }
                    }.buttonStyle(.plain).accessibilityLabel(tint)
                }
            }
            if adding {
                Divider()
                if row.initialized {
                    Text("Ajouter et configurer").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    setup("Dépôt distant", value: row.target?.path ?? "À définir", editor: .remote(row))
                    setup("Identité", value: row.author.isEmpty ? "À définir" : row.author, editor: .author(row))
                    if let target = row.target {
                        if !target.ssh {
                            setup("Jeton", value: store.config.credential(for: target)?.displayName ?? "À associer",
                                  editor: .request(target))
                        }
                        let protection = store.config.pushRules[target.path] == nil ? "Aucune" : store.pushActive ? "Active" : "En pause"
                        setup("Protection des pushs", value: protection, editor: .push(row))
                    }
                } else {
                    LabeledContent("Dépôt Git", value: "Non initialisé")
                }
                if let setupError { Text(setupError).foregroundStyle(.orange) }
            }
        }
    }

    private func setup(_ title: String, value: String, editor: Editor) -> some View {
        Button {
            do {
                try save()
                store.editor = editor
            } catch { setupError = error.localizedDescription }
        } label: {
            HStack {
                Text(title)
                Spacer()
                Text(value).lineLimit(1).truncationMode(.middle).foregroundStyle(Palette.lilac)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(.rect)
        }.buttonStyle(.plain)
    }

    private func save() throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw GateError("Indiquez le nom du projet.") }
        style.name = trimmed == row.title ? nil : trimmed
        if adding {
            try store.addProjects([row], style: style)
        } else {
            var next = store.config
            next.styles[row.directory.path] = style
            try store.commit(next)
        }
    }
}

struct RemoteEditor: View {
    let store: Store
    let row: Repository
    @State private var address: String

    init(store: Store, row: Repository) {
        self.store = store
        self.row = row
        _address = State(initialValue: store.workspace.git.editableRemote(row) ?? "")
    }

    var body: some View {
        EditorSheet(title: row.remote == nil ? "Ajouter un dépôt distant" : "Modifier le dépôt distant",
                    action: "Enregistrer", save: {
            let url = address.trimmingCharacters(in: .whitespacesAndNewlines)
            try store.workspace.git.setRemote(url, for: row)
            let rows = try store.reload(row)
            guard rows.contains(where: { $0.remote == (row.remote ?? "origin") && $0.target == Destination(remote: url) })
            else { throw GateError("Git a enregistré l’adresse mais une autre règle redirige les pushs. Vérifiez la destination.") }
        }) {
            Text(row.shortPath).foregroundStyle(.secondary)
            if let target = row.target {
                LabeledContent(row.remote ?? "origin", value: target.path)
                Text("Les règles de push et les jetons restent liés à leur destination actuelle.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Field(name: "Adresse HTTPS ou SSH · \(row.remote ?? "origin")") {
                TextField("https://git.example.org/equipe/projet.git", text: $address)
            }
            Text("Si Git définit une adresse de push distincte, seule celle-ci sera modifiée.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
