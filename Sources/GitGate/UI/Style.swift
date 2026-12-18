import SwiftUI

enum Ink {
    static let canvas = Color(hex: 0x0b0c10)
    static let side = Color(hex: 0x0e0f13)
    static let panel = Color(hex: 0x121318)
    static let raised = Color(hex: 0x1b1c22)
    static let selected = Color(hex: 0x22242a)
    static let outline = Color(hex: 0x303139)
    static let line = Color(hex: 0x26272f)
    static let text = Color(hex: 0xf6f6f7)
    static let muted = Color(hex: 0xa2a5b0)
    static let mint = GateMark.mint
    static let amber = Color(hex: 0xf3bd78)
}

extension Color {
    init(hex: Int) {
        self.init(.sRGB, red: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
                  blue: Double(hex & 255) / 255, opacity: 1)
    }
}

struct ActionStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: ButtonStyleConfiguration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .padding(.horizontal, 15).frame(height: 37)
            .foregroundStyle(primary ? Ink.canvas : Ink.text)
            .background(primary ? Ink.text : Ink.raised, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(primary ? .clear : Ink.outline))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.4)
            .contentShape(.rect)
    }
}

struct Hairline: View {
    var body: some View { Rectangle().fill(Ink.line).frame(height: 1) }
}

extension View {
    func panel() -> some View {
        background(Ink.panel)
            .clipShape(.rect(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Ink.outline))
    }

    func hovering() -> some View { modifier(Hover()) }

    func tableHeader() -> some View {
        font(.system(size: 13, weight: .medium))
            .foregroundStyle(Ink.muted)
            .padding(.horizontal, 19).frame(height: 42)
            .background(Color.white.opacity(0.018))
    }

}

private struct Hover: ViewModifier {
    @State private var over = false
    func body(content: Content) -> some View {
        content.contentShape(.rect)
            .background(over ? Color.white.opacity(0.038) : Color.clear)
            .onHover { over = $0 }
    }
}

struct ServerMark: View {
    var size: CGFloat = 23
    var body: some View {
        Image(systemName: "server.rack")
            .font(.system(size: size, weight: .regular))
            .foregroundStyle(Ink.mint)
            .frame(width: size + 4, height: size + 4)
    }
}

struct TitleRow: View {
    let name: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).font(.system(size: 15, weight: .semibold))
            Text(subtitle).font(.system(size: 13)).foregroundStyle(Ink.muted)
        }.lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct EmptyState: View {
    let icon: String
    let title: String
    let detail: String
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                ForEach(0..<3) { i in
                    RoundedRectangle(cornerRadius: 18)
                        .fill(i == 2 ? Ink.raised : Ink.panel)
                        .overlay(RoundedRectangle(cornerRadius: 18).stroke(i == 2 ? Ink.mint.opacity(0.48) : Ink.outline))
                        .frame(width: 80, height: 80)
                        .rotationEffect(.degrees(Double(i - 2) * -13))
                        .offset(x: CGFloat(i - 2) * 9, y: CGFloat(i - 2) * 5)
                }
                Image(systemName: icon).font(.system(size: 34, weight: .light)).foregroundStyle(Ink.mint)
            }.padding(.vertical, 28)
            Text(title).font(.system(size: 21, weight: .semibold)).tracking(-0.4)
            Text(detail).foregroundStyle(Ink.muted).multilineTextAlignment(.center)
                .lineSpacing(3).frame(maxWidth: 375).fixedSize(horizontal: false, vertical: true).padding(.top, 9)
        }.frame(maxWidth: .infinity, minHeight: 320).padding(.bottom, 15).panel()
    }
}
