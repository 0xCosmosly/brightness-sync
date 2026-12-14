import AppKit
import CoreGraphics
import MonitorControlSyncCore
import SwiftUI

/// `MonitorControlSync --render-screenshots <dir>` renders the popover and each setup step to PNG
/// with sample data (no real displays touched). Used to check the UI against the Paper designs and
/// to refresh docs/images.
@MainActor
enum ScreenshotRenderer {
    private final class SampleBackend: BrightnessBackend {
        let displays = [
            DisplayDescriptor(id: 1, name: "Built-in Retina Display", isBuiltIn: true, transport: .displayServices, persistentKey: "builtin"),
            DisplayDescriptor(id: 3, name: "Studio Display", isBuiltIn: false, transport: .displayServices, persistentKey: "studio"),
        ]
        func controllableDisplays() -> [DisplayDescriptor] { displays }
        func readBrightness(for display: DisplayDescriptor) -> Float? { 0.62 }
        func writeBrightness(_ brightness: Float, to display: DisplayDescriptor) -> Bool { true }
    }

    private final class SampleStore: BrightnessStore {
        var lastBrightness: Float? = 0.62
        var lastSourceName: String? = "Built-in Retina Display"
        var lastUpdatedAt: Date? = Date().addingTimeInterval(-120)
        var syncEnabled = true
    }

    static func run(outputDirectory: String) {
        let dir = URL(fileURLWithPath: outputDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let coordinator = SyncCoordinator(backend: SampleBackend(), store: SampleStore(), scheduleAfter: { _, _ in })
        coordinator.start()
        let settings = AppSettingsModel(windowFiller: WindowFiller(), loginItemManager: LoginItemManager())

        save(PopoverView(coordinator: coordinator, settings: settings, onOpenSetup: {}, onQuit: {}), to: dir.appendingPathComponent("popover.png"))
        let names = ["setup_welcome", "setup_windows", "setup_monitorcontrol", "setup_finish"]
        for (step, name) in names.enumerated() {
            save(SetupWizardView(settings: settings, coordinator: coordinator, step: step, onFinish: {}), to: dir.appendingPathComponent("\(name).png"))
        }
        let icon = BrandMark.appIconImage(size: 512)
        if let tiff = icon.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: dir.appendingPathComponent("app_icon.png"))
        }
    }

    private static func save<V: View>(_ view: V, to url: URL) {
        let renderer = ImageRenderer(content:
            view
                .background(Color(nsColor: .windowBackgroundColor))
                .environment(\.colorScheme, .light)
        )
        renderer.scale = 2
        guard let image = renderer.nsImage,
              let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: url)
        print("wrote", url.path)
    }
}
