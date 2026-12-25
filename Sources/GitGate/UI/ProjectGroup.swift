import Foundation

/* The full remote namespace keeps subgroups and different servers separate.
   Local folders and unsupported remotes remain visible after the organizations. */
struct ProjectGroup: Identifiable {
    let id: String
    let title: String
    let rows: [Repository]

    static func sections(for projects: [Repository]) -> [ProjectGroup] {
        let groups = Dictionary(grouping: projects) { $0.target?.scope }
        let scopes = groups.keys.compactMap { $0 }
        let owners = Dictionary(grouping: scopes, by: \.owner)
        var sections = scopes.map { scope -> ProjectGroup in
            var title = scope.owner.isEmpty ? scope.host : scope.owner
            if !scope.owner.isEmpty, owners[scope.owner]?.count != 1 { title += " · " + scope.host }
            return ProjectGroup(id: scope.path, title: title, rows: groups[scope] ?? [])
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }

        if let ungrouped = groups[nil] {
            let other = ungrouped.filter { $0.remote != nil }
            let local = ungrouped.filter { $0.remote == nil }
            if !other.isEmpty { sections.append(ProjectGroup(id: ":other", title: "Autres", rows: other)) }
            if !local.isEmpty { sections.append(ProjectGroup(id: ":local", title: "Locaux", rows: local)) }
        }
        return sections
    }
}
