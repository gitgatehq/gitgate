import SwiftUI

enum Palette {
    static let sidebar = Color(white: 0.083)
    static let canvas = Color(white: 0.106)
    static let line = Color.white.opacity(0.085)
    static let muted = Color(white: 0.64)
    static let mint = GateMark.mint
    static let lilac = Color(red: 0.77, green: 0.68, blue: 1)
    static let sky = Color(red: 0.55, green: 0.78, blue: 1)
    static let apricot = Color(red: 1, green: 0.72, blue: 0.46)
    static let adaptiveMint = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.52, green: 0.88, blue: 0.72, alpha: 1)
            : NSColor(srgbRed: 0, green: 0.46, blue: 0.35, alpha: 1)
    })
}

struct TitleRow: View {
    let name: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name).fontWeight(.medium)
            if !subtitle.isEmpty { Text(subtitle).font(.callout).foregroundStyle(.secondary) }
        }.lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DetailTitle: View {
    let icon: String
    let name: String
    let subtitle: String

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: icon).font(.title2).foregroundStyle(Palette.adaptiveMint)
                .frame(width: 44, height: 44).background(Palette.adaptiveMint.opacity(0.12), in: .rect(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.title2.bold()).textSelection(.enabled)
                Text(subtitle).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }.padding(.bottom, 4)
    }
}
