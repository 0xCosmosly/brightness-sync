import AppKit
import Foundation

/// Reads and changes the MonitorControl settings that matter when running alongside Monitor Control Sync.
enum MonitorControlSettings {
    static let bundleID = "app.monitorcontrol.MonitorControl"
    private static let domain = bundleID as CFString

    /// MonitorControl's "Sync brightness changes from Built-in and Apple displays". It copies brightness
    /// *changes* between displays, which fights Monitor Control Sync and can dim both screens to black.
    static let brightnessSyncKey = "enableBrightnessSync"
    /// MonitorControl's combined hardware + software dimming. When on, MonitorControl rewrites the
    /// monitor's color (gamma) table every time it connects, and dims below the hardware minimum in a
    /// way Monitor Control Sync can't see or sync.
    static let disableCombinedDimmingKey = "disableCombinedBrightness"

    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    static var isBrightnessSyncOn: Bool { bool(brightnessSyncKey) ?? false }
    /// MonitorControl's default is combined dimming on (disableCombinedBrightness = false).
    static var isCombinedDimmingOn: Bool { !(bool(disableCombinedDimmingKey) ?? false) }

    private static func bool(_ key: String) -> Bool? {
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue(key as CFString, domain) else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    /// Writes MonitorControl settings. MonitorControl is quit first (so it can't overwrite them on exit)
    /// and reopened afterwards if it was running.
    static func apply(_ values: [String: Bool], completion: @escaping () -> Void) {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        running.forEach { $0.terminate() }

        DispatchQueue.global(qos: .userInitiated).async {
            let deadline = Date().addingTimeInterval(6)
            while running.contains(where: { !$0.isTerminated }) && Date() < deadline {
                usleep(100_000)
            }
            guard running.allSatisfy(\.isTerminated) else {
                NSLog("MonitorControlSettings: timed out waiting for MonitorControl to quit; skipping preference write")
                DispatchQueue.main.async(execute: completion)
                return
            }
            for (key, value) in values {
                CFPreferencesSetAppValue(key as CFString, value as CFBoolean, domain)
            }
            CFPreferencesAppSynchronize(domain)

            DispatchQueue.main.async {
                if !running.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
                    let config = NSWorkspace.OpenConfiguration()
                    config.activates = false
                    NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
                        DispatchQueue.main.async(execute: completion)
                    }
                } else {
                    completion()
                }
            }
        }
    }
}
