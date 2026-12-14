import AppKit
import Foundation

// Renders AppIcon.iconset: a white rounded tile with the black Monitor Control Sync mark,
// matching Harness Sync's icon style. Keep the mark in sync with `BrandMark` in
// Sources/MonitorControlSyncApp/DesignSystem.swift (and the Paper "App Icon" artboard).

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func drawMark(in rect: NSRect, context: CGContext) {
    context.saveGState()
    context.translateBy(x: rect.minX, y: rect.maxY)
    context.scaleBy(x: rect.width / 18, y: -rect.height / 18)
    context.setStrokeColor(NSColor.black.cgColor)
    context.setLineJoin(.round)
    func deg(_ d: CGFloat) -> CGFloat { d * .pi / 180 }

    context.setLineWidth(1.6)
    context.setLineCap(.butt)
    context.addArc(center: CGPoint(x: 9, y: 9), radius: 7.1, startAngle: deg(-93), endAngle: deg(-173), clockwise: true)
    context.strokePath()
    context.addArc(center: CGPoint(x: 9, y: 9), radius: 7.1, startAngle: deg(87), endAngle: deg(7), clockwise: true)
    context.strokePath()

    context.setLineWidth(1.35)
    context.move(to: CGPoint(x: 6.2, y: 4.5))
    context.addLine(to: CGPoint(x: 11.8, y: 4.5))
    context.addLine(to: CGPoint(x: 10.5, y: 7.4))
    context.addLine(to: CGPoint(x: 7.5, y: 7.4))
    context.closePath()
    context.strokePath()

    context.move(to: CGPoint(x: 7.5, y: 7.4))
    context.addLine(to: CGPoint(x: 7.5, y: 13.1))
    context.addQuadCurve(to: CGPoint(x: 8.3, y: 13.9), control: CGPoint(x: 7.5, y: 13.9))
    context.addLine(to: CGPoint(x: 9.7, y: 13.9))
    context.addQuadCurve(to: CGPoint(x: 10.5, y: 13.1), control: CGPoint(x: 10.5, y: 13.9))
    context.addLine(to: CGPoint(x: 10.5, y: 7.4))
    context.strokePath()

    context.setLineCap(.round)
    context.move(to: CGPoint(x: 9, y: 9.3))
    context.addLine(to: CGPoint(x: 9, y: 11.0))
    context.strokePath()
    context.restoreGState()
}

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixelSize, pixelsHigh: pixelSize,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx

    let s = CGFloat(pixelSize)
    let inset = s * 0.094
    let tile = NSBezierPath(
        roundedRect: NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2),
        xRadius: s * 0.18, yRadius: s * 0.18
    )
    NSColor.white.setFill()
    tile.fill()
    NSColor.black.withAlphaComponent(0.12).setStroke()
    tile.lineWidth = max(1, s * 0.005)
    tile.stroke()

    let markInset = s * 0.254
    drawMark(in: NSRect(x: markInset, y: markInset, width: s - markInset * 2, height: s - markInset * 2), context: ctx.cgContext)

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

for (filename, px) in sizes {
    if let data = renderIcon(pixelSize: px) {
        try data.write(to: outputDir.appendingPathComponent(filename))
    }
}
