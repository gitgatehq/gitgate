import AppKit

// Finder places the two live icons over this background using layout.json.
let bounds = NSRect(x: 0, y: 0, width: 580, height: 324)
let mint = NSColor(srgbRed: 0.06, green: 0.53, blue: 0.39, alpha: 1)
let ink = NSColor(srgbRed: 0.09, green: 0.13, blue: 0.16, alpha: 1)

func centered(_ text: String, y: CGFloat, font: NSFont, color: NSColor) {
    let line = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color])
    line.draw(at: CGPoint(x: round(bounds.midX - line.size().width / 2), y: y))
}

for scale in [1, 2] {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 580 * scale, pixelsHigh: 324 * scale,
                                 bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                 colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSGraphicsContext.current!.cgContext.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    let base = NSColor(srgbRed: 0.92, green: 0.97, blue: 0.95, alpha: 1)
    NSGradient(starting: .white, ending: base)!.draw(in: bounds, angle: -90)
    centered("Install GitGate", y: 247, font: .systemFont(ofSize: 26, weight: .semibold), color: ink)
    centered("Drag GitGate to the Applications folder.", y: 218, font: .systemFont(ofSize: 15),
             color: ink.withAlphaComponent(0.7))

    let arrow = NSBezierPath()
    arrow.move(to: CGPoint(x: 261, y: 139))
    arrow.line(to: CGPoint(x: 319, y: 139))
    arrow.move(to: CGPoint(x: 306, y: 152))
    arrow.line(to: CGPoint(x: 319, y: 139))
    arrow.line(to: CGPoint(x: 306, y: 126))
    arrow.lineWidth = 3.5
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    mint.setStroke()
    arrow.stroke()
    NSGraphicsContext.restoreGraphicsState()

    let name = scale == 1 ? "background.png" : "background@2x.png"
    try image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: name))
}
