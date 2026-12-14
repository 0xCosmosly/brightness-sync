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

        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { [weak self] _ in
            self?.coordinator.poll()
        }
        if let pollTimer {
            RunLoop.main.add(pollTimer, forMode: .common)
        }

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
        let canvasSize = NSSize(width: 21, height: 18)
        let image = NSImage(size: canvasSize, flipped: false) { rect in
            let flashlightName = syncEnabled ? "flashlight.on.fill" : "flashlight.off.fill"
            let flashlightConfig = NSImage.SymbolConfiguration(pointSize: 13.5, weight: .semibold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))

            if let flashlight = NSImage(systemSymbolName: flashlightName, accessibilityDescription: "Monitor Control Sync")?
                .withSymbolConfiguration(flashlightConfig) {
                let drawSize = flashlight.size
                let flashlightRect = NSRect(
                    x: 1.5,
                    y: (rect.height - drawSize.height) / 2,
                    width: drawSize.width,
                    height: drawSize.height
                )
                flashlight.draw(in: flashlightRect)
            }

            let syncConfig = NSImage.SymbolConfiguration(pointSize: 8.5, weight: .bold)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.black]))

            if let syncBadge = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)?
                .withSymbolConfiguration(syncConfig) {
                let badgeSize = syncBadge.size
                let badgeRect = NSRect(
                    x: rect.width - badgeSize.width - 0.5,
                    y: 2.0,
                    width: badgeSize.width,
                    height: badgeSize.height
                )

                // Clear a small margin behind the sync badge so both symbols stay legible.
                NSGraphicsContext.current?.cgContext.saveGState()
                NSGraphicsContext.current?.cgContext.setBlendMode(.clear)
                let cutout = badgeRect.insetBy(dx: -1.2, dy: -1.2)
                NSBezierPath(ovalIn: cutout).fill()
                NSGraphicsContext.current?.cgContext.restoreGState()

                syncBadge.draw(in: badgeRect)
            }

            return true
        }

        image.isTemplate = true
        return image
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
