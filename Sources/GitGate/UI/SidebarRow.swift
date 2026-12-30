import SwiftUI

extension Store {
    func title(for row: Repository) -> String {
        style(for: row).name ?? row.title
    }

    func subtitle(for row: Repository, status: RepoStatus) -> String {
        guard let target = row.target else { return status.rawValue }
        let source = row.remote == "origin" ? target.scope.host : row.remote ?? target.scope.host
        let state = status == .inactive ? "Inactif" : status.rawValue
        return source + " · " + state
    }

    func style(for row: Repository) -> ProjectStyle {
        if let style = config.styles[row.directory.path] { return style }
        switch row.name.lowercased() {
        case "web", "website": return ProjectStyle(symbol: "globe", tint: "sky")
        case "api", "server", "auth": return ProjectStyle(symbol: "server.rack", tint: "mint")
        case "app", "ios": return ProjectStyle(symbol: "square.3.layers.3d", tint: "lilac")
        case "workers", "runtime": return ProjectStyle(symbol: "terminal", tint: "apricot")
        default: return ProjectStyle()
        }
    }
}

extension RepoStatus {
    var dot: Color {
        if warning { return Palette.apricot }
        return [.matched, .ssh, .publicRead].contains(self) ? Palette.mint : Palette.muted
    }
}

struct SidebarRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color
    let dot: Color?
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                    .background(tint.opacity(0.115), in: .rect(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 13, weight: .medium))
                    HStack(spacing: 6) {
                        if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
                        Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.muted)
                    }
                }
                .lineLimit(1).truncationMode(.middle)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(Color.white.opacity(selected ? 0.085 : hovering ? 0.045 : 0),
                        in: .rect(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(selected ? Palette.line : .clear))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title + " · " + subtitle)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { hovering = $0 }
    }
}
