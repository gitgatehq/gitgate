import SwiftUI

/*
 * Shared detail layout
 */
struct DetailHeading: View {
    let title: String
    let subtitle: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 48, height: 48)
                .background(tint.opacity(0.11), in: .rect(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 22, weight: .semibold)).tracking(-0.5)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.muted)
                }
            }
            .lineLimit(1).truncationMode(.middle)
        }
        .padding(.bottom, 5)
    }
}

struct DetailGroup<Content: View>: View {
    let title: String
    let edit: (() -> Void)?
    let content: Content

    init(_ title: String, edit: (() -> Void)? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.edit = edit
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                if let edit {
                    Button("Modifier", action: edit).buttonStyle(.plain).foregroundStyle(Palette.lilac)
                }
            }
            VStack(spacing: 0) { content }
                .buttonStyle(.plain)
                .background(Color.white.opacity(0.029))
                .clipShape(.rect(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Palette.line))
        }
    }
}

var separator: some View {
    Rectangle().fill(Palette.line).frame(height: 1).padding(.leading, 50)
}

struct DetailRow<Value: View>: View {
    let symbol: String
    let color: Color
    let title: String
    @ViewBuilder let value: () -> Value
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 16)).frame(width: 22).foregroundStyle(color)
            Text(title).fontWeight(.medium)
            Spacer(minLength: 4)
            value()
        }
        .font(.system(size: 14)).lineLimit(1).truncationMode(.middle)
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
        .background(Color.white.opacity(hovering ? 0.035 : 0))
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}

struct Chevron: View {
    var body: some View {
        Image(systemName: "chevron.right").font(.caption.weight(.medium))
            .foregroundStyle(Palette.muted).frame(width: 20)
    }
}
