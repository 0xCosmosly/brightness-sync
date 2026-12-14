import AppKit
import Foundation

// Renders AppIcon.iconset: Harness Sync-style white rounded tile with the black flashlight + sync
// glyph used in the menu bar. Keep in sync with `BrandMark` in
// Sources/MonitorControlSyncApp/DesignSystem.swift.

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

/// Same glyph as BrandMark.glyph: 21×18pt menu bar canvas multiplied by `scale`.
func glyph(scale: CGFloat) -> NSImage {
    NSImage(size: NSSize(width: 21 * scale, height: 18 * scale), flipped: false) { rect in
        let flashlightConfig = NSImage.SymbolConfiguration(pointSize: 13.5 * scale, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
        if let flashlight = NSImage(systemSymbolName: "flashlight.on.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(flashlightConfig) {
            let size = flashlight.size
            flashlight.draw(in: NSRect(x: 1.5 * scale, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
        }
        let syncConfig = NSImage.SymbolConfiguration(pointSize: 8.5 * scale, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))
        if let badge = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
            .withSymbolConfiguration(syncConfig) {
            let size = badge.size
            let badgeRect = NSRect(x: rect.width - size.width - 0.5 * scale, y: 2.0 * scale, width: size.width, height: size.height)
            if let context = NSGraphicsContext.current?.cgContext {
                context.saveGState()
                context.setBlendMode(.clear)
                NSBezierPath(ovalIn: badgeRect.insetBy(dx: -1.2 * scale, dy: -1.2 * scale)).fill()
                context.restoreGState()
            }
            badge.draw(in: badgeRect)
        }
        return true
    }
}

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: pixelSize, pixelsHigh: pixelSize,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
    ), let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    rep.size = NSSize(width: pixelSize, height: pixelSize)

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

    let mark = glyph(scale: s * 0.56 / 21)
    mark.draw(in: NSRect(x: (s - mark.size.width) / 2, y: (s - mark.size.height) / 2, width: mark.size.width, height: mark.size.height))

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
