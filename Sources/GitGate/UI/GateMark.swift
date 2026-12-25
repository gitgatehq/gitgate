import SwiftUI

// Native menu template and macOS launcher artwork.
struct GateMark: Shape {
    static let mint = Color(.sRGB, red: 132 / 255, green: 223 / 255, blue: 182 / 255)

    @MainActor @ViewBuilder static var logo: some View {
        if let image = NSImage(named: "logo-white") {
            Image(nsImage: image).renderingMode(.template).resizable().scaledToFit().foregroundStyle(mint)
        } else {
            // SwiftPM previews run outside the packaged app.
            GateMark().fill(mint, style: FillStyle(eoFill: true))
        }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func polygon(_ points: [(CGFloat, CGFloat)]) {
            path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
            path.closeSubpath()
        }
        polygon([(1, 8), (17, 0), (22, 2.5), (6, 11), (6, 28), (1, 25.5)])
        polygon([(11, 14), (31, 4), (31, 24), (15, 32), (11, 30)])
        polygon([(16, 17), (16, 26), (26, 21), (26, 12)])
        return path.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 32, y: rect.height / 32))
    }

    @MainActor static let menuIcon: NSImage = {
        let icon = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { rect in
            let path = NSBezierPath(cgPath: GateMark().path(in: rect).cgPath)
            path.windingRule = .evenOdd
            NSColor.black.setFill()
            path.fill()
            return true
        }
        icon.isTemplate = true
        return icon
    }()
}
