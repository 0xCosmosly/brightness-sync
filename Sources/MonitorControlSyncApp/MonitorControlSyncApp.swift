import AppKit
import MonitorControlSyncCore
import Combine
import CoreGraphics
import SwiftUI
import IOKit.ps

private func displayReconfigurationCallback(
    displayID: CGDirectDisplayID,
    flags: CGDisplayChangeSummaryFlags,
    userInfo: UnsafeMutableRawPointer?
) {
    guard !flags.contains(.beginConfigurationFlag), let userInfo else { return }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(userInfo).takeUnretainedValue()
    let added = flags.contains(.addFlag)
    DispatchQueue.main.async {
        if added {
            delegate.handleDisplayAdded(displayID)
        }
        delegate.handleDisplayTopologyChanged()
    }
}

private func powerSourceChangedCallback(_ context: UnsafeMutableRawPointer?) {
    guard let context else { return }
    let delegate = Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue()
    DispatchQueue.main.async {
        delegate.handlePowerSourceChanged()
    }
}

@main
struct MonitorControlSyncMain {
    static func main() {
        let args = CommandLine.arguments
        if let flag = args.firstIndex(of: "--render-screenshots"), flag + 1 < args.count {
            _ = NSApplication.shared
            MainActor.assumeIsolated { ScreenshotRenderer.run(outputDirectory: args[flag + 1]) }
            return
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let initialLoginItemConfiguredKey = "MonitorControlSync.didConfigureInitialLoginItem"

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var pollTimer: Timer?
    private var currentPollInterval: TimeInterval = 0
    private var cancellables: Set<AnyCancellable> = []
    private var topologyDebounceWorkItem: DispatchWorkItem?
    private var isRegisteredForDisplayEvents = false
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var lastPowerSourceType: String?

    private let backend = MacOSBrightnessBackend()
    private lazy var coordinator = SyncCoordinator(backend: backend)
    private let loginItemManager = LoginItemManager()
    private let windowFiller = WindowFiller()
    private let trueToneSmoother = TrueToneSmoother()
    private lazy var settingsModel = AppSettingsModel(windowFiller: windowFiller, loginItemManager: loginItemManager)
    private lazy var setupController = SetupWindowController(settings: settingsModel, coordinator: coordinator)

    func applicationDidFinishLaunching(_ notification: Notification) {
        if terminateIfDuplicateInstance() {
            return
        }

        migrateLegacySettingsIfNeeded()
        configureInitialLoginItemIfNeeded()
        setupStatusItem()
        setupPopover()
        observeCoordinator()
        observeSystemEvents()

        coordinator.start()
        updateStatusIcon(syncEnabled: coordinator.syncEnabled)
        updatePollTimer(displayCount: coordinator.displays.count, userActive: coordinator.isUserAdjustmentActive)

        if settingsModel.needsAttention {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.showSetup()
            }
        }
    }

    func showSetup() {
        popover?.performClose(nil)
        setupController.present()
    }

    func applicationWillTerminate(_ notification: Notification) {
        pollTimer?.invalidate()
        pollTimer = nil
        trueToneSmoother.releaseAll()
        topologyDebounceWorkItem?.cancel()
        if isRegisteredForDisplayEvents {
            let userInfo = Unmanaged.passUnretained(self).toOpaque()
            CGDisplayRemoveReconfigurationCallback(displayReconfigurationCallback, userInfo)
            isRegisteredForDisplayEvents = false
        }
        if let powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSourceRunLoopSource, .defaultMode)
            self.powerSourceRunLoopSource = nil
        }
    }

    func handleDisplayAdded(_ displayID: CGDirectDisplayID) {
        trueToneSmoother.displayAdded(displayID)
    }

    func handleDisplayTopologyChanged() {
        topologyDebounceWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.coordinator.handleTopologyChange()
            self?.windowFiller.handleDisplayTopologyChanged()
        }
        topologyDebounceWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: workItem)
    }

    func handlePowerSourceChanged() {
        // IOKit posts this for any battery info update; only react to AC <-> battery transitions.
        let source = Self.currentPowerSourceType()
        defer { lastPowerSourceType = source }
        guard let previous = lastPowerSourceType, previous != source else { return }
        coordinator.handlePowerSourceChange()
    }

    private static func currentPowerSourceType() -> String? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else { return nil }
        return IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
    }

    // MARK: - Setup

    private func terminateIfDuplicateInstance() -> Bool {
        guard let bundleID = Bundle.main.bundleIdentifier else { return false }
        let currentPID = ProcessInfo.processInfo.processIdentifier
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .filter { $0.processIdentifier != currentPID }
        if !others.isEmpty {
            NSApp.terminate(nil)
            return true
        }
        return false
    }

    /// The app was previously called "Brightness Sync" (bundle ID io.github.0xcosmosly.BrightnessSync).
    /// Carry its saved brightness and switches over once. The login item is registered fresh.
    private func migrateLegacySettingsIfNeeded() {
        let defaults = UserDefaults.standard
        let migratedKey = "MonitorControlSync.didMigrateLegacySettings"
        guard !defaults.bool(forKey: migratedKey) else { return }
        defaults.set(true, forKey: migratedKey)

        let legacyDomain = "io.github.0xcosmosly.BrightnessSync" as CFString
        let legacyPrefix = "BrightnessSync."
        CFPreferencesAppSynchronize(legacyDomain)
        guard let keys = CFPreferencesCopyKeyList(legacyDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? [String] else { return }
        for key in keys where key.hasPrefix(legacyPrefix) && key != legacyPrefix + "didConfigureInitialLoginItem" {
            let newKey = "MonitorControlSync." + key.dropFirst(legacyPrefix.count)
            guard defaults.object(forKey: newKey) == nil,
                  let value = CFPreferencesCopyAppValue(key as CFString, legacyDomain) else { continue }
            defaults.set(value, forKey: newKey)
        }
    }

    private func configureInitialLoginItemIfNeeded() {
        guard Bundle.main.bundlePath.hasSuffix(".app") else { return }
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: Self.initialLoginItemConfiguredKey) else { return }
        defaults.set(true, forKey: Self.initialLoginItemConfiguredKey)
        loginItemManager.setEnabled(true)
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Monitor Control Sync"
            button.imagePosition = .imageOnly
        }
        statusItem = item
    }

    private func setupPopover() {
        let view = PopoverView(
            coordinator: coordinator,
            settings: settingsModel,
            onOpenSetup: { [weak self] in self?.showSetup() },
            onQuit: { NSApp.terminate(nil) }
        )
        let host = NSHostingController(rootView: view)
        host.sizingOptions = .preferredContentSize

        let pop = NSPopover()
        pop.contentViewController = host
        pop.behavior = .transient
        pop.animates = true
        popover = pop
    }

    private func observeCoordinator() {
        coordinator.$syncEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                self?.updateStatusIcon(syncEnabled: enabled)
            }
            .store(in: &cancellables)

        Publishers.CombineLatest(
            coordinator.$displays.map(\.count).removeDuplicates(),
            coordinator.$isUserAdjustmentActive.removeDuplicates()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] count, userActive in
            self?.updatePollTimer(displayCount: count, userActive: userActive)
        }
        .store(in: &cancellables)
    }

    /// Adaptive polling:
    /// - 33 ms (30 Hz) while the user is actively adjusting brightness with 2+ displays connected,
    /// - 100 ms (10 Hz) when 2+ displays are connected and idle,
    /// - 300 ms on a single laptop display.
    private func updatePollTimer(displayCount: Int, userActive: Bool) {
        let desired: TimeInterval
        if displayCount >= 2 {
            desired = userActive ? 0.033 : 0.1
        } else {
            desired = 0.3
        }
        guard desired != currentPollInterval else { return }
        currentPollInterval = desired
        pollTimer?.invalidate()
        let timer = Timer.scheduledTimer(withTimeInterval: desired, repeats: true) { [weak self] _ in
            self?.coordinator.poll()
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func observeSystemEvents() {
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        if CGDisplayRegisterReconfigurationCallback(displayReconfigurationCallback, userInfo) == .success {
            isRegisteredForDisplayEvents = true
        }

        lastPowerSourceType = Self.currentPowerSourceType()
        if let source = IOPSNotificationCreateRunLoopSource(powerSourceChangedCallback, userInfo)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            powerSourceRunLoopSource = source
        }

        let workspaceNC = NSWorkspace.shared.notificationCenter
        workspaceNC.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.coordinator.handleWake()
        }

        workspaceNC.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.coordinator.handleWake()
        }

        for name in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            workspaceNC.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.coordinator.handleSleep()
            }
        }
    }

    private func updateStatusIcon(syncEnabled: Bool) {
        guard let button = statusItem?.button else { return }
        button.image = makeMenuBarIcon(syncEnabled: syncEnabled)
        button.contentTintColor = nil
        button.appearsDisabled = !syncEnabled
    }

    private func makeMenuBarIcon(syncEnabled: Bool) -> NSImage {
        BrandMark.menuBarImage(syncEnabled: syncEnabled)
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let popover, let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            settingsModel.refresh()
            coordinator.poll()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
