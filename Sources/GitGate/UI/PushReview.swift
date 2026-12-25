import SwiftUI

struct PushReview: View {
    let path: String
    let directory: URL
    let changes: [PushUpdate.Summary]
    let mode: PushRule.Mode

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            DetailTitle(icon: "checkmark.shield", name: "Autoriser le push ?", subtitle: path)
            Text((directory.path as NSString).abbreviatingWithTildeInPath)
                .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(changes.indices, id: \.self) { i in
                        update(changes[i])
                        if i < changes.count - 1 { Divider() }
                    }
                }
                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(16)
            }
            .background(.white.opacity(0.045), in: .rect(cornerRadius: 12))
            HStack {
                Text(changes.count == 1 ? "Une destination" : "\(changes.count) destinations")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Refuser") { NSApp.stopModal(withCode: .cancel) }.keyboardShortcut(.cancelAction)
                Button(mode == .touch ? "Autoriser avec Touch ID" : "Autoriser une fois") {
                    NSApp.stopModal(withCode: .OK)
                }.buttonStyle(.borderedProminent)
            }.controlSize(.large)
        }.padding(24).frame(width: 560, height: 460).tint(Palette.adaptiveMint).preferredColorScheme(.dark)
    }

    private func update(_ change: PushUpdate.Summary) -> some View {
        let branch = change.ref.hasPrefix("refs/heads/")
        let name = branch ? String(change.ref.dropFirst("refs/heads/".count)) : change.ref
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(name, systemImage: branch ? "arrow.triangle.branch" : "tag").font(.headline)
                Spacer()
                Text(change.action).fontWeight(.medium)
                    .foregroundStyle(change.warning ? Color.orange : Palette.adaptiveMint)
            }
            if let count = change.commits {
                Text(count == 1 ? "1 commit" : "\(count) commits")
            }
            if !change.stats.isEmpty { Text(change.stats).foregroundStyle(.secondary) }
            if !change.details.isEmpty {
                Text(change.details).font(.system(.callout, design: .monospaced))
            }
            DisclosureGroup("Détails") {
                Text(change.range).font(.system(.caption, design: .monospaced))
                if !change.details.isEmpty { Text("Aperçu limité aux 10 derniers commits.").font(.caption) }
            }
        }
    }
}
