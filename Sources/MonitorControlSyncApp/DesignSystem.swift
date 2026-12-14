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
            .opacity(configuration.isPressed ? 0.8 : 1.0)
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
            .opacity(configuration.isPressed ? 0.6 : 1.0)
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

/// Monitor Control Sync's mark: Harness Sync's two open enclosing arcs around a line-drawn flashlight.
/// Geometry is on an 18×18 grid with a top-left origin (matches the Paper "App Icon" artboard).
enum BrandMark {
    static func draw(in rect: NSRect, color: NSColor = .black) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        // Map the 18-unit, y-down design grid into `rect`.
        context.translateBy(x: rect.minX, y: rect.maxY)
        context.scaleBy(x: rect.width / 18, y: -rect.height / 18)
        context.setStrokeColor(color.cgColor)
        context.setLineJoin(.round)

        func deg(_ d: CGFloat) -> CGFloat { d * .pi / 180 }
        // Arcs (y-down grid, so angles are mirrored relative to Harness Sync's y-up drawing).
        context.setLineWidth(1.6)
        context.setLineCap(.butt)
        context.addArc(center: CGPoint(x: 9, y: 9), radius: 7.1, startAngle: deg(-93), endAngle: deg(-173), clockwise: true)
        context.strokePath()
        context.addArc(center: CGPoint(x: 9, y: 9), radius: 7.1, startAngle: deg(87), endAngle: deg(7), clockwise: true)
        context.strokePath()

        // Flashlight head, body and switch.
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

    /// White rounded tile with the black mark (same proportions as Harness Sync's app icon).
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
            let markInset = size * 0.254
            draw(in: NSRect(x: markInset, y: markInset, width: size - markInset * 2, height: size - markInset * 2))
            return true
        }
    }
}
