import AppKit
import ApplicationServices
import CoreGraphics

/// When an external monitor connects, macOS moves the Dock off the laptop screen but leaves laptop
/// windows at their old, Dock-squeezed size, so a strip of wallpaper shows at the bottom.
/// `WindowFiller` re-fills those windows to the laptop's usable area using the Accessibility API.
/// It also re-fills on disconnect: Chromium-based apps on macOS 27 can leave a window short of the
/// laptop's usable area when macOS moves it back from the unplugged display.
///
/// Filled on the laptop screen:
/// - every Brave Browser window,
/// - the focused window of the frontmost app,
/// - any window that was already filling the laptop screen's width (the ones the Dock squeezed).
/// Minimized, native full-screen and non-standard windows (dialogs, palettes) are left alone.
final class WindowFiller {
    static let enabledKey = "MonitorControlSync.fillWindowsOnConnect"
    private static let alwaysFillBundleIDs: Set<String> = [
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
    ]

    /// macOS 27.3 split the old Accessibility permission into System & App Protection Override and
    /// lets people scope it to chosen apps ("Choose Apps"). A scoped grant still passes
    /// `AXIsProcessTrusted()`, so check each app before touching it. This keeps the app from
    /// reaching into apps the user did not choose (and from triggering per-app prompts).
    private static let usesScopedAppControl = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
    private static let targetBundleIdentifierKey = "AXTrustedCheckOptionTargetBundleIdentifier"
    private static let targetAllApplications = "*"

    private var lastExternalCount: Int
    private var pendingWork: [DispatchWorkItem] = []

    static var permissionName: String {
        if usesScopedAppControl { return "System & App Protection Override" }
        if ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 0, patchVersion: 0)) {
            return "Device Control and Data Access"
        }
        return "Accessibility"
    }

    static var shortPermissionName: String {
        switch permissionName {
        case "System & App Protection Override": return "Window control access"
        case "Device Control and Data Access": return "Device control access"
        default: return "Accessibility access"
        }
    }

    /// True when macOS 27.3+ granted only "Choose Apps" rather than "Override System Protections".
    static var isScopedToChosenApps: Bool {
        usesScopedAppControl && hasAccessibility && !trustsAllApplications
    }

    private static var trustsAllApplications: Bool {
        guard usesScopedAppControl else { return true }
        return AXIsProcessTrustedWithOptions(
            [targetBundleIdentifierKey: targetAllApplications] as CFDictionary
        )
    }

    /// On macOS 27.3+ with "Choose Apps", true only for apps the user picked. Before macOS 27.3
    /// (or with a full override) every app is trusted.
    private static func isTrusted(_ app: NSRunningApplication) -> Bool {
        guard usesScopedAppControl else { return true }
        guard let bundleID = app.bundleIdentifier else { return false }
        return AXIsProcessTrustedWithOptions(
            [targetBundleIdentifierKey: bundleID] as CFDictionary
        )
    }

    var isEnabled: Bool {
        get {
            // Off until the user opts in during setup.
            if UserDefaults.standard.object(forKey: Self.enabledKey) == nil { return false }
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
    }

    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    @discardableResult
    static func requestAccessibility(prompt: Bool) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    init() {
        lastExternalCount = Self.externalDisplayCount()
    }

    /// Call on every display reconfiguration; fills windows when an external display connects or
    /// disconnects (macOS 27 Chromium workaround on unplug).
    func handleDisplayTopologyChanged() {
        let count = Self.externalDisplayCount()
        defer { lastExternalCount = count }
        guard count != lastExternalCount, isEnabled else { return }

        pendingWork.forEach { $0.cancel() }
        pendingWork.removeAll()
        // The Dock moves to the new main display and the laptop's usable area changes a moment later.
        for delay in [1.5, 3.5] {
            let work = DispatchWorkItem { [weak self] in self?.fillLaptopWindows() }
            pendingWork.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
    }

    func fillLaptopWindows() {
        guard Self.hasAccessibility,
              let laptop = Self.builtInScreen(),
              let primary = NSScreen.screens.first else { return }

        // Accessibility uses top-left-origin coordinates relative to the primary display.
        let visible = laptop.visibleFrame
        let full = laptop.frame
        let target = CGRect(
            x: visible.minX,
            y: primary.frame.maxY - visible.maxY,
            width: visible.width,
            height: visible.height
        )
        let laptopAX = CGRect(
            x: full.minX,
            y: primary.frame.maxY - full.maxY,
            width: full.width,
            height: full.height
        )

        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let trustsAllApps = Self.trustsAllApplications
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && !app.isHidden {
            guard trustsAllApps || Self.isTrusted(app) else { continue }
            let appElement = AXUIElementCreateApplication(app.processIdentifier)
            let alwaysFill = app.bundleIdentifier.map { Self.alwaysFillBundleIDs.contains($0) } ?? false
            let focused = app.processIdentifier == frontPID ? Self.focusedWindow(of: appElement) : nil

            for window in Self.windows(of: appElement) {
                guard Self.isFillable(window), let frame = Self.frame(of: window),
                      frame.width >= 500, frame.height >= 350,
                      laptopAX.contains(CGPoint(x: frame.midX, y: frame.midY)) else { continue }

                let isFocused = focused.map { CFEqual($0, window) } ?? false
                let spansWidth = abs(frame.minX - target.minX) <= 2 && abs(frame.width - target.width) <= 2
                guard alwaysFill || isFocused || spansWidth else { continue }
                // Already filling (within a couple of points): leave it untouched.
                if abs(frame.minY - target.minY) <= 6 && abs(frame.maxY - target.maxY) <= 2 && spansWidth { continue }

                Self.setFrame(target, of: window)
            }
        }
    }

    // MARK: - Helpers

    private static func externalDisplayCount() -> Int {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, &ids, &count) == .success else { return 0 }
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 && CGDisplayIsActive($0) != 0 }.count
    }

    private static func builtInScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
            return CGDisplayIsBuiltin(CGDirectDisplayID(number.uint32Value)) != 0
        }
    }

    private static func windows(of app: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement] else { return [] }
        return windows
    }

    private static func focusedWindow(of app: AXUIElement) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    private static func isFillable(_ window: AXUIElement) -> Bool {
        if boolAttribute(window, kAXMinimizedAttribute) == true { return false }
        if boolAttribute(window, "AXFullScreen") == true { return false }
        var subrole: CFTypeRef?
        if AXUIElementCopyAttributeValue(window, kAXSubroleAttribute as CFString, &subrole) == .success,
           let subrole = subrole as? String, subrole != (kAXStandardWindowSubrole as String) {
            return false
        }
        var settable: DarwinBoolean = false
        guard AXUIElementIsAttributeSettable(window, kAXSizeAttribute as CFString, &settable) == .success,
              settable.boolValue else { return false }
        return true
    }

    private static func boolAttribute(_ element: AXUIElement, _ name: String) -> Bool? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return (value as? NSNumber)?.boolValue
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var posValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &posValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let posValue, let sizeValue else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        AXValueGetValue(posValue as! AXValue, .cgPoint, &origin)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: origin, size: size)
    }

    private static func setFrame(_ target: CGRect, of window: AXUIElement) {
        var origin = target.origin
        if let position = AXValueCreate(.cgPoint, &origin) {
            AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        }
        // macOS may hold the window a few points lower than requested (notched menu bar);
        // size it so the bottom edge still lands on the bottom of the usable area.
        let actualTop = frame(of: window)?.minY ?? target.minY
        var size = CGSize(width: target.width, height: target.maxY - max(actualTop, target.minY))
        if let sizeValue = AXValueCreate(.cgSize, &size) {
            AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, sizeValue)
        }
    }
}
