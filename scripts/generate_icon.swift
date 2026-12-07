import AppKit
import Foundation

guard CommandLine.arguments.count == 2 else {
    fputs("Usage: generate_icon.swift <output-iconset-dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx

    let s = CGFloat(pixelSize)
    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let path = NSBezierPath(roundedRect: rect, xRadius: s * 0.22, yRadius: s * 0.22)

    let gradient = NSGradient(colors: [
        NSColor(calibratedRed: 0.12, green: 0.14, blue: 0.22, alpha: 1.0),
        NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.12, alpha: 1.0)
    ])
    gradient?.draw(in: path, angle: -90)

    NSColor(white: 1.0, alpha: 0.12).setStroke()
    path.lineWidth = max(1, s * 0.015)
    path.stroke()

    // Draw flashlight + sync badge cleanly scaled inside the rounded icon.
    let symbolSize = s * 0.44
    let config = NSImage.SymbolConfiguration(pointSize: symbolSize, weight: .semibold)
    if let flashlight = NSImage(systemSymbolName: "flashlight.on.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(config) {
        let tinted = NSImage(size: flashlight.size)
        tinted.lockFocus()
        let symRect = NSRect(origin: .zero, size: flashlight.size)
        flashlight.draw(in: symRect)
        NSColor(calibratedRed: 1.0, green: 0.80, blue: 0.24, alpha: 1.0).set()
        symRect.fill(using: .sourceAtop)
        tinted.unlockFocus()

        let drawRect = NSRect(
            x: (s - flashlight.size.width) * 0.44,
            y: (s - flashlight.size.height) / 2,
            width: flashlight.size.width,
            height: flashlight.size.height
        )
        tinted.draw(in: drawRect)
    }

    let badgeConfig = NSImage.SymbolConfiguration(pointSize: s * 0.22, weight: .bold)
    if let syncBadge = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
        .withSymbolConfiguration(badgeConfig) {
        let tinted = NSImage(size: syncBadge.size)
        tinted.lockFocus()
        let symRect = NSRect(origin: .zero, size: syncBadge.size)
        syncBadge.draw(in: symRect)
        NSColor.white.set()
        symRect.fill(using: .sourceAtop)
        tinted.unlockFocus()

        let badgeRect = NSRect(
            x: s * 0.56,
            y: s * 0.22,
            width: syncBadge.size.width,
            height: syncBadge.size.height
        )
        tinted.draw(in: badgeRect)
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in sizes {
    if let data = renderIcon(pixelSize: px) {
        try data.write(to: outputDir.appendingPathComponent(filename))
    }
}
