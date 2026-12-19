import AppKit
import Combine
import MonitorControlSyncCore

/// Live view of the app's switches and the outside state they depend on (Accessibility access,
/// MonitorControl's settings, the login item), shared by the menu popover and the setup wizard.
final class AppSettingsModel: ObservableObject {
    static let smoothTrueToneKey = "MonitorControlSync.smoothTrueToneOnConnect"
    static let completedSetupKey = "MonitorControlSync.didCompleteSetup"

    let windowFiller: WindowFiller
    let loginItemManager: LoginItemManager

    @Published private(set) var accessibilityAllowed = WindowFiller.hasAccessibility
    @Published private(set) var monitorControlInstalled = MonitorControlSettings.isInstalled
    @Published private(set) var monitorControlSyncOn = MonitorControlSettings.isBrightnessSyncOn
    @Published private(set) var monitorControlCombinedDimmingOn = MonitorControlSettings.isCombinedDimmingOn
    @Published private(set) var changingMonitorControl = false

    private var timer: Timer?
    private var cancellables: Set<AnyCancellable> = []

    init(windowFiller: WindowFiller, loginItemManager: LoginItemManager) {
        self.windowFiller = windowFiller
        self.loginItemManager = loginItemManager
        loginItemManager.objectWillChange
            .sink { [weak self] _ in self?.objectWillChange.send() }
            .store(in: &cancellables)
    }

    // MARK: Switches

    var fillWindowsEnabled: Bool {
        get { windowFiller.isEnabled }
        set {
            objectWillChange.send()
            windowFiller.isEnabled = newValue
        }
    }

    var smoothTrueToneEnabled: Bool {
        get { UserDefaults.standard.object(forKey: Self.smoothTrueToneKey) as? Bool ?? true }
        set {
            objectWillChange.send()
            UserDefaults.standard.set(newValue, forKey: Self.smoothTrueToneKey)
        }
    }

    var startAtLogin: Bool {
        get { loginItemManager.isEnabled }
        set {
            _ = loginItemManager.setEnabled(newValue)
            loginItemManager.refresh()
        }
    }

    var hasCompletedSetup: Bool {
        get { UserDefaults.standard.bool(forKey: Self.completedSetupKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.completedSetupKey) }
    }

    // MARK: Requirements

    var accessibilityNeeded: Bool { fillWindowsEnabled && !accessibilityAllowed }
    var monitorControlConflict: Bool { monitorControlInstalled && monitorControlSyncOn }

    var windowControlAccessDetail: String {
        if accessibilityAllowed {
            return WindowFiller.isScopedToChosenApps
                ? "Monitor Control Sync can resize only the apps you chose. It's only used for that."
                : "Monitor Control Sync can resize windows. It's only used for that."
        }
        if ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)) {
            return "Needed only to resize windows. In System Settings click + and add Monitor Control Sync, choose Choose Apps (not Override System Protections), then pick Brave Browser and set it to At Any Time."
        }
        return "Needed to resize windows, and only used for that. Click Allow, then turn on Monitor Control Sync in the list."
    }

    var windowControlAccessButtonTitle: String {
        if ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0)) {
            return "Open System Settings…"
        }
        return "Allow Accessibility Access…"
    }

    /// Setup should open by itself: first run, or something required has gone missing.
    var needsAttention: Bool { !hasCompletedSetup || accessibilityNeeded || monitorControlConflict }

    // MARK: Refresh

    func refresh() {
        loginItemManager.refresh()
        let allowed = WindowFiller.hasAccessibility
        let installed = MonitorControlSettings.isInstalled
        let syncOn = MonitorControlSettings.isBrightnessSyncOn
        let combinedOn = MonitorControlSettings.isCombinedDimmingOn
        if allowed != accessibilityAllowed {
            accessibilityAllowed = allowed
            // Fill any squeezed laptop windows as soon as permission is granted, without
            // making the user reconnect the monitor just to trigger it.
            if allowed && fillWindowsEnabled {
                windowFiller.fillLaptopWindows()
            }
        }
        if installed != monitorControlInstalled { monitorControlInstalled = installed }
        if syncOn != monitorControlSyncOn { monitorControlSyncOn = syncOn }
        if combinedOn != monitorControlCombinedDimmingOn { monitorControlCombinedDimmingOn = combinedOn }
    }

    /// Re-check every second while a window that shows this state is open (catches Accessibility grants).
    func startLiveRefresh() {
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stopLiveRefresh() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: Actions

    func requestAccessibility() {
        // After an update macOS can keep a stale "on" entry for the old build; clear ours so the prompt
        // adds a fresh one.
        if let bundleID = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", bundleID]
            try? reset.run()
            reset.waitUntilExit()
        }
        WindowFiller.requestAccessibility(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func turnOffMonitorControlSync() {
        applyMonitorControl([MonitorControlSettings.brightnessSyncKey: false])
    }

    func turnOffMonitorControlCombinedDimming() {
        applyMonitorControl([MonitorControlSettings.disableCombinedDimmingKey: true])
    }

    private func applyMonitorControl(_ values: [String: Bool]) {
        guard !changingMonitorControl else { return }
        changingMonitorControl = true
        MonitorControlSettings.apply(values) { [weak self] in
            self?.changingMonitorControl = false
            self?.refresh()
        }
    }

    func openLoginItemsSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}
