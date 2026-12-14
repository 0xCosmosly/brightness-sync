import AppKit
import ApplicationServices
import MonitorControlSyncCore

/// First-run setup (and re-check) window: asks about window filling, gets Accessibility access when
/// needed, and makes MonitorControl's settings suitable for running alongside Monitor Control Sync.
final class SetupChecklistWindowController: NSWindowController, NSWindowDelegate {
    static let completedKey = "MonitorControlSync.didCompleteSetup"

    private enum Status { case ok, needed, recommended, info }

    private let windowFiller: WindowFiller
    private let loginItemManager: LoginItemManager
    private let rowsStack = NSStackView()
    private var refreshTimer: Timer?
    private var busy = false
    private var lastSignature = ""

    init(windowFiller: WindowFiller, loginItemManager: LoginItemManager) {
        self.windowFiller = windowFiller
        self.loginItemManager = loginItemManager
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 420),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Monitor Control Sync Setup"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        buildContent()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: - When to show

    /// Required items: no MonitorControl brightness sync, and Accessibility if window filling is on.
    static func needsAttention(windowFiller: WindowFiller) -> Bool {
        if !UserDefaults.standard.bool(forKey: completedKey) { return true }
        if windowFiller.isEnabled && !WindowFiller.hasAccessibility { return true }
        if MonitorControlSettings.isInstalled && MonitorControlSettings.isBrightnessSyncOn { return true }
        return false
    }

    func present() {
        refresh(force: true)
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        refreshTimer?.invalidate()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func windowWillClose(_ notification: Notification) {
        refreshTimer?.invalidate()
        refreshTimer = nil
        UserDefaults.standard.set(true, forKey: Self.completedKey)
    }

    // MARK: - Layout

    private func buildContent() {
        let title = NSTextField(labelWithString: "Set up Monitor Control Sync")
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString:
            "Monitor Control Sync keeps your laptop and monitor brightness matched. A few settings make it work smoothly, especially alongside MonitorControl."
        )
        subtitle.textColor = .secondaryLabelColor
        subtitle.font = .systemFont(ofSize: 12)

        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.spacing = 14

        let done = NSButton(title: "Done", target: self, action: #selector(doneClicked))
        done.keyEquivalent = "\r"
        done.bezelStyle = .rounded
        let footer = NSStackView(views: [NSView(), done])
        footer.orientation = .horizontal

        let main = NSStackView(views: [title, subtitle, rowsStack, footer])
        main.orientation = .vertical
        main.alignment = .leading
        main.spacing = 14
        main.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 18, right: 22)
        main.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(main)
        NSLayoutConstraint.activate([
            main.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            main.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            main.topAnchor.constraint(equalTo: content.topAnchor),
            main.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 520),
            subtitle.widthAnchor.constraint(equalToConstant: 476),
            rowsStack.widthAnchor.constraint(equalToConstant: 476),
            footer.widthAnchor.constraint(equalToConstant: 476),
        ])
        window?.contentView = content
    }

    private func refresh(force: Bool = false) {
        guard !busy else { return }
        loginItemManager.refresh()
        let signature = [
            windowFiller.isEnabled, WindowFiller.hasAccessibility,
            MonitorControlSettings.isInstalled, MonitorControlSettings.isBrightnessSyncOn,
            MonitorControlSettings.isCombinedDimmingOn, loginItemManager.isEnabled, loginItemManager.requiresApproval,
        ].map { $0 ? "1" : "0" }.joined()
        guard force || signature != lastSignature else { return }
        lastSignature = signature
        rowsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }

        // 1. Ask whether to fill laptop windows on connect.
        let fillSwitch = NSSwitch()
        fillSwitch.state = windowFiller.isEnabled ? .on : .off
        fillSwitch.target = self
        fillSwitch.action = #selector(fillToggled(_:))
        addRow(
            status: .info,
            title: "Fill laptop windows when a monitor connects?",
            detail: "When you plug in a monitor, macOS moves the Dock but leaves laptop windows squeezed, with a gap at the bottom. Turn this on to resize Brave and the window you're using on the laptop to fill the screen.",
            accessory: fillSwitch
        )

        // 2. Accessibility, only needed for window filling.
        if windowFiller.isEnabled {
            let trusted = WindowFiller.hasAccessibility
            addRow(
                status: trusted ? .ok : .needed,
                title: trusted ? "Accessibility access is allowed" : "Allow Accessibility access",
                detail: trusted
                    ? "Needed to resize windows. It's only used for that."
                    : "Needed to resize windows. Click Allow, then turn on Monitor Control Sync in the list. After an app update you may need to do this again.",
                accessory: trusted ? nil : button("Allow…", #selector(allowAccessibility))
            )
        }

        // 3–4. MonitorControl companion settings.
        if MonitorControlSettings.isInstalled {
            let syncOn = MonitorControlSettings.isBrightnessSyncOn
            addRow(
                status: syncOn ? .needed : .ok,
                title: syncOn ? "Turn off MonitorControl's \"Sync brightness\"" : "MonitorControl's \"Sync brightness\" is off",
                detail: "MonitorControl's own sync copies brightness changes between screens. Running both can push your screens down to black. Monitor Control Sync does the syncing instead; MonitorControl's keys and sliders keep working.",
                accessory: syncOn ? button("Turn Off", #selector(turnOffMonitorControlSync)) : nil
            )

            let combinedOn = MonitorControlSettings.isCombinedDimmingOn
            addRow(
                status: combinedOn ? .recommended : .ok,
                title: combinedOn ? "Turn off MonitorControl's combined dimming (recommended)" : "MonitorControl's combined dimming is off",
                detail: "With it on, MonitorControl rewrites the monitor's colors each time it connects, which can cause a flicker, and it dims below the hardware minimum in a way that can't be synced. Turning it off means the darkest setting is the monitor's own minimum.",
                accessory: combinedOn ? button("Turn Off", #selector(turnOffCombinedDimming)) : nil
            )
        }

        // 5. Open at login.
        let loginOn = loginItemManager.isEnabled
        addRow(
            status: loginOn ? .ok : .recommended,
            title: loginOn ? "Opens at login" : "Open at login",
            detail: loginOn ? "Monitor Control Sync starts automatically when you log in." : "Start Monitor Control Sync automatically so brightness is synced as soon as you log in.",
            accessory: loginOn ? nil : button(loginItemManager.requiresApproval ? "Approve…" : "Turn On", #selector(turnOnLogin))
        )
    }

    private func addRow(status: Status, title: String, detail: String, accessory: NSView?) {
        let (symbol, color): (String, NSColor) = {
            switch status {
            case .ok: return ("checkmark.circle.fill", .systemGreen)
            case .needed: return ("exclamationmark.circle.fill", .systemOrange)
            case .recommended: return ("circle.dashed", .systemBlue)
            case .info: return ("questionmark.circle", .secondaryLabelColor)
            }
        }()
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = color
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        icon.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = NSTextField(wrappingLabelWithString: title)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.preferredMaxLayoutWidth = 340
        let detailLabel = NSTextField(wrappingLabelWithString: detail)
        detailLabel.font = .systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.preferredMaxLayoutWidth = 340
        let texts = NSStackView(views: [titleLabel, detailLabel])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 3
        texts.widthAnchor.constraint(equalToConstant: 340).isActive = true

        var views: [NSView] = [icon, texts, NSView()]
        if let accessory { views.append(accessory) }
        let row = NSStackView(views: views)
        row.orientation = .horizontal
        row.alignment = .top
        row.spacing = 10
        rowsStack.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
    }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        let b = NSButton(title: title, target: self, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .regular
        return b
    }

    // MARK: - Actions

    @objc private func fillToggled(_ sender: NSSwitch) {
        windowFiller.isEnabled = (sender.state == .on)
        refresh()
    }

    @objc private func allowAccessibility() {
        // After an update macOS can keep a stale "on" entry that no longer applies; clear ours so the
        // prompt adds a fresh one.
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

    @objc private func turnOffMonitorControlSync() {
        applyMonitorControl([MonitorControlSettings.brightnessSyncKey: false])
    }

    @objc private func turnOffCombinedDimming() {
        applyMonitorControl([MonitorControlSettings.disableCombinedDimmingKey: true])
    }

    private func applyMonitorControl(_ values: [String: Bool]) {
        busy = true
        rowsStack.arrangedSubviews.forEach { ($0 as? NSStackView)?.arrangedSubviews.compactMap { $0 as? NSButton }.forEach { $0.isEnabled = false } }
        MonitorControlSettings.apply(values) { [weak self] in
            self?.busy = false
            self?.refresh()
        }
    }

    @objc private func turnOnLogin() {
        if loginItemManager.requiresApproval {
            if let url = URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension") {
                NSWorkspace.shared.open(url)
            }
        } else {
            _ = loginItemManager.setEnabled(true)
        }
        refresh()
    }

    @objc private func doneClicked() {
        window?.close()
    }
}
