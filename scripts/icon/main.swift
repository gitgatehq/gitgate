import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let mark = GateMark().path(in: CGRect(x: 0, y: 0, width: 38, height: 38)).cgPath
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = base * scale
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                     bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
        let ctx = NSGraphicsContext.current!.cgContext
        let unit = CGFloat(pixels) / 64
        ctx.scaleBy(x: unit, y: unit)
        let tile = NSBezierPath(roundedRect: NSRect(x: 5, y: 5, width: 54, height: 54), xRadius: 12, yRadius: 12)
        NSGradient(starting: NSColor(srgbRed: 0.18, green: 0.2, blue: 0.22, alpha: 1),
                   ending: NSColor(srgbRed: 0.04, green: 0.05, blue: 0.075, alpha: 1))!.draw(in: tile, angle: -90)
        NSColor.white.withAlphaComponent(0.18).setStroke()
        tile.lineWidth = 0.4
        tile.stroke()
        ctx.translateBy(x: 13, y: 51)
        ctx.scaleBy(x: 1, y: -1)
        ctx.addPath(mark)
        ctx.setFillColor(NSColor(GateMark.mint).cgColor)
        ctx.fillPath(using: .evenOdd)
        NSGraphicsContext.restoreGraphicsState()
        let name = "icon_\(base)x\(base)" + (scale == 2 ? "@2x" : "") + ".png"
        try image.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent(name))
    }
}
