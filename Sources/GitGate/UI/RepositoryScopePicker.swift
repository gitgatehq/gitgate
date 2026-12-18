import SwiftUI

struct RepositoryScopePicker: View {
    let group: String
    @Binding var allRepositories: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Repository access").font(.system(size: 13, weight: .medium)).foregroundStyle(Ink.muted)
            VStack(spacing: 0) {
                option(false, title: "This repository only", detail: "Ask before using this token elsewhere.")
                Hairline()
                option(true, title: "All repositories in \(group)",
                       detail: "Current and future repositories, excluding subgroups.")
            }.panel()
        }
    }

    private func option(_ shared: Bool, title: String, detail: String) -> some View {
        let selected = allRepositories == shared
        return Button {
            allRepositories = shared
        } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 16)).foregroundStyle(selected ? Ink.mint : Ink.muted)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.system(size: 13)).foregroundStyle(Ink.muted)
                }.lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 15).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Ink.mint.opacity(0.06) : .clear)
            .hovering()
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).help(title)
    }
}
