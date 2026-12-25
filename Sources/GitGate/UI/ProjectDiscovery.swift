import SwiftUI

struct ProjectDiscovery: View {
    let store: Store
    let folder: URL
    @Environment(\.dismiss) private var dismiss
    @State private var found: [Repository]?
    @State private var chosen = Set<URL>()
    @State private var failures = 0

    var body: some View {
        Group {
            if let found {
                if found.count == 1, let row = found.first {
                    ProjectEditor(store: store, row: row, adding: true)
                } else if found.isEmpty {
                    VStack(spacing: 18) {
                        Text("Impossible de lire ce dossier. Vérifiez les autorisations.")
                        Button("Fermer") { dismiss() }
                    }.padding(28)
                } else {
                    EditorSheet(title: "Choisir les projets", action: "Ajouter (\(chosen.count))", save: {
                        try store.addProjects(found.filter { chosen.contains($0.directory) })
                    }) {
                        HStack {
                            Text(folder.lastPathComponent).foregroundStyle(.secondary)
                            Spacer()
                            Button(chosen.count == found.count ? "Tout désélectionner" : "Tout sélectionner") {
                                chosen = chosen.count == found.count ? [] : Set(found.map(\.directory))
                            }.buttonStyle(.link)
                        }
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                ForEach(found) { row in
                                    Toggle(isOn: Binding(get: { chosen.contains(row.directory) }, set: { on in
                                        if on { chosen.insert(row.directory) } else { chosen.remove(row.directory) }
                                    })) {
                                        TitleRow(name: store.title(for: row), subtitle: row.shortPath)
                                    }
                                }
                            }.padding(4)
                        }.frame(maxHeight: 280).scrollBounceBehavior(.basedOnSize)
                        if failures > 0 { Text("Dossiers illisibles · \(failures)").foregroundStyle(.orange) }
                    }
                }
            } else {
                VStack(spacing: 18) {
                    ProgressView("Recherche des dépôts…")
                    Button("Annuler") { dismiss() }.keyboardShortcut(.cancelAction)
                }.frame(width: 380, height: 190)
            }
        }.task {
            let git = store.workspace.git, path = folder.path
            let job = Task.detached { git.scan(Configuration(folders: [path])) }
            let scan = await withTaskCancellationHandler { await job.value } onCancel: { job.cancel() }
            guard !Task.isCancelled else { return }
            failures = scan.failures
            var seen = Set<URL>()
            found = scan.rows.filter { seen.insert($0.directory).inserted && ($0.initialized || failures == 0) }
        }
    }
}
