import AppKit
import SwiftUI

// MARK: - Paper Design System
//
// Shared with the other 0xCosmosly menu bar apps (Harness Sync): white cards with a hairline border,
// 7pt-radius controls, system blue as the single accent, semantic green/orange pills.
// Designs: Paper file "Monitor Control Sync Design".

enum Paper {
    static let accent = Color(nsColor: .systemBlue)
    static let success = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let hairline = Color.primary.opacity(0.08)
    static let rowFill = Color.primary.opacity(0.03)
    static let tileStroke = Color(red: 209 / 255, green: 209 / 255, blue: 214 / 255)
}

struct PaperCard<Content: View>: View {
    var padding: CGFloat = 16
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Paper.hairline, lineWidth: 1))
        .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
    }
}

struct PaperWhiteButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(isEnabled ? Color.primary : Color(nsColor: .secondaryLabelColor))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(isEnabled ? 0.15 : 0.10), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .contentShape(Rectangle())
    }
}

struct PaperPillButtonStyle: ButtonStyle {
    var tintColor: Color = Paper.accent

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(tintColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(tintColor.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(tintColor.opacity(0.24), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .contentShape(Rectangle())
    }
}

struct PaperProminentButtonStyle: ButtonStyle {
    var tintColor: Color = Paper.accent
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(isEnabled ? Color.white : Color(nsColor: .secondaryLabelColor))
            .padding(.horizontal, 14)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 7).fill(isEnabled ? tintColor : Color(nsColor: .separatorColor).opacity(0.35)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(isEnabled ? Color.clear : Color.primary.opacity(0.12), lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .contentShape(Rectangle())
    }
}

/// Plain text-style footer button (Setup…, Quit).
struct PaperQuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
            .padding(.horizontal, 6)
            .padding(.vertical, 5)
            .opacity(configuration.isPressed ? 0.75 : 1.0)
            .contentShape(Rectangle())
    }
}

/// "● Synced" / "● Action Required" status capsule.
struct StatusPill: View {
    let text: String
    var color: Color = Paper.success

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(text)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.14)))
    }
}

/// White rounded tile holding a symbol, like Harness Sync's provider badges.
struct IconTile: View {
    let systemName: String
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(Color.white)
            RoundedRectangle(cornerRadius: 6).stroke(Paper.tileStroke, lineWidth: 0.8)
            Image(systemName: systemName)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(Paper.accent)
        }
        .frame(width: size, height: size)
    }
}

/// Thin level bar (Harness Sync's runway gauge).
struct LevelBar: View {
    let value: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule().fill(Paper.accent).frame(width: max(0, min(1, value)) * geo.size.width)
            }
        }
        .frame(height: 6)
    }
}

// MARK: - Brand mark

/// Monitor Control Sync's one icon: SF Symbols `flashlight.on.fill` with an
/// `arrow.triangle.2.circlepath` sync badge. The menu bar item, the app icon and the setup header all
/// draw this same glyph, so they always match. Base canvas is the 21×18pt menu bar size.
enum BrandMark {
    static let baseSize = NSSize(width: 21, height: 18)

    /// The glyph on a transparent 21×18 canvas multiplied by `scale`.
    static func glyph(scale: CGFloat = 1, syncEnabled: Bool = true, color: NSColor = .black) -> NSImage {
        let canvas = NSSize(width: baseSize.width * scale, height: baseSize.height * scale)
        return NSImage(size: canvas, flipped: false) { rect in
            let flashlightName = syncEnabled ? "flashlight.on.fill" : "flashlight.off.fill"
            let flashlightConfig = NSImage.SymbolConfiguration(pointSize: 13.5 * scale, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            if let flashlight = NSImage(systemSymbolName: flashlightName, accessibilityDescription: "Monitor Control Sync")?
                .withSymbolConfiguration(flashlightConfig) {
                let size = flashlight.size
                flashlight.draw(in: NSRect(x: 1.5 * scale, y: (rect.height - size.height) / 2, width: size.width, height: size.height))
            }

            let syncConfig = NSImage.SymbolConfiguration(pointSize: 8.5 * scale, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
            if let badge = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
                .withSymbolConfiguration(syncConfig) {
                let size = badge.size
                let badgeRect = NSRect(x: rect.width - size.width - 0.5 * scale, y: 2.0 * scale, width: size.width, height: size.height)
                // Clear a margin behind the badge so both symbols stay legible.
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

    /// Template image for the menu bar (white on dark menu bars, black on light ones).
    static func menuBarImage(syncEnabled: Bool) -> NSImage {
        let image = glyph(syncEnabled: syncEnabled)
        image.isTemplate = true
        return image
    }

    /// White rounded tile with the black glyph (Harness Sync's app icon proportions).
    static func appIconImage(size: CGFloat = 128) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: false) { _ in
            let inset = size * 0.094
            let tile = NSBezierPath(
                roundedRect: NSRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2),
                xRadius: size * 0.18,
                yRadius: size * 0.18
            )
            NSColor.white.setFill()
            tile.fill()
            NSColor.black.withAlphaComponent(0.12).setStroke()
            tile.lineWidth = max(1, size * 0.005)
            tile.stroke()
            // Glyph spans ~56% of the icon width, optically centered.
            let scale = size * 0.56 / baseSize.width
            let mark = glyph(scale: scale)
            mark.draw(in: NSRect(
                x: (size - mark.size.width) / 2,
                y: (size - mark.size.height) / 2,
                width: mark.size.width,
                height: mark.size.height
            ))
            return true
        }
    }
}
