import AppKit
import MonitorControlSyncCore
import Combine

final class PopoverViewController: NSViewController {
    private let coordinator: SyncCoordinator
    private let loginItemManager: LoginItemManager
    private let windowFiller: WindowFiller
    private let onOpenSetup: () -> Void
    private let onQuit: () -> Void

    private var cancellables: Set<AnyCancellable> = []
    private var isDraggingSlider = false

    private let headerIcon = NSImageView()
    private let statusBadge = NSTextField(labelWithString: "Ready")
    private let statusBadgeContainer = NSView()

    private let percentLabel = NSTextField(labelWithString: "50%")
    private let brightnessSlider = NSSlider(value: 0.5, minValue: 0.0, maxValue: 1.0, target: nil, action: nil)
    private let lastSourceLabel = NSTextField(labelWithString: "")

    private let displaysStack = NSStackView()
    private var displayRowPercentLabels: [CGDirectDisplayID: NSTextField] = [:]
    private var renderedDisplayKeys: [String] = []
    private let singleDisplayHint = NSTextField(labelWithString: "Connect an external display to sync automatically.")

    private let syncSwitch = NSSwitch()
    private let loginSwitch = NSSwitch()
    private let fillSwitch = NSSwitch()
    private let accessibilityButton = NSButton(title: "Allow Accessibility access to fill windows…", target: nil, action: nil)
    private let approvalButton = NSButton(title: "Approve in Login Items Settings…", target: nil, action: nil)
    private let loginErrorLabel = NSTextField(wrappingLabelWithString: "")
    private let conflictLabel = NSTextField(wrappingLabelWithString:
        "MonitorControl's \"Sync brightness\" is on, which can dim your screens to black. Click Setup… below to turn it off."
    )

    init(
        coordinator: SyncCoordinator,
        loginItemManager: LoginItemManager,
        windowFiller: WindowFiller,
        onOpenSetup: @escaping () -> Void,
        onQuit: @escaping () -> Void
    ) {
        self.onOpenSetup = onOpenSetup
        self.coordinator = coordinator
        self.loginItemManager = loginItemManager
        self.windowFiller = windowFiller
        self.onQuit = onQuit
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false
        self.view = root

        let mainStack = NSStackView()
        mainStack.orientation = .vertical
        mainStack.alignment = .leading
        mainStack.spacing = 11
        mainStack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(mainStack)

        NSLayoutConstraint.activate([
            root.widthAnchor.constraint(equalToConstant: 292),
            mainStack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            mainStack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            mainStack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 14),
            mainStack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -14)
        ])

        mainStack.addArrangedSubview(buildHeaderRow())
        mainStack.addArrangedSubview(makeSeparator())
        mainStack.addArrangedSubview(buildBrightnessSection())
        mainStack.addArrangedSubview(buildDisplaysSection())
        mainStack.addArrangedSubview(makeSeparator())
        mainStack.addArrangedSubview(buildSettingsSection())
        mainStack.addArrangedSubview(makeSeparator())
        mainStack.addArrangedSubview(buildFooterRow())

        for subview in mainStack.arrangedSubviews {
            subview.widthAnchor.constraint(equalTo: mainStack.widthAnchor).isActive = true
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        bindState()
        refreshUI()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        loginItemManager.refresh()
        refreshUI()
    }

    // MARK: - Section Builders

    private func buildHeaderRow() -> NSView {
        headerIcon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
        headerIcon.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = NSTextField(labelWithString: "Monitor Control Sync")
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)

        statusBadge.font = .systemFont(ofSize: 10.5, weight: .medium)
        statusBadge.alignment = .center
        statusBadge.translatesAutoresizingMaskIntoConstraints = false

        statusBadgeContainer.wantsLayer = true
        statusBadgeContainer.layer?.cornerRadius = 9
        statusBadgeContainer.translatesAutoresizingMaskIntoConstraints = false
        statusBadgeContainer.addSubview(statusBadge)
        NSLayoutConstraint.activate([
            statusBadge.topAnchor.constraint(equalTo: statusBadgeContainer.topAnchor, constant: 2.5),
            statusBadge.bottomAnchor.constraint(equalTo: statusBadgeContainer.bottomAnchor, constant: -2.5),
            statusBadge.leadingAnchor.constraint(equalTo: statusBadgeContainer.leadingAnchor, constant: 8),
            statusBadge.trailingAnchor.constraint(equalTo: statusBadgeContainer.trailingAnchor, constant: -8)
        ])

        let row = NSStackView(views: [headerIcon, titleLabel, NSView(), statusBadgeContainer])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 7
        return row
    }

    private func buildBrightnessSection() -> NSView {
        let title = NSTextField(labelWithString: "Synced Brightness")
        title.font = .systemFont(ofSize: 12, weight: .medium)

        percentLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        percentLabel.textColor = .secondaryLabelColor
        percentLabel.setContentHuggingPriority(.required, for: .horizontal)

        let labelRow = NSStackView(views: [title, NSView(), percentLabel])
        labelRow.orientation = .horizontal
        labelRow.alignment = .centerY

        let minIcon = makeSymbolView("sun.min", pointSize: 11, color: .secondaryLabelColor)
        let maxIcon = makeSymbolView("sun.max.fill", pointSize: 11, color: .secondaryLabelColor)

        brightnessSlider.isContinuous = true
        brightnessSlider.controlSize = .small
        brightnessSlider.target = self
        brightnessSlider.action = #selector(sliderChanged(_:))

        let sliderRow = NSStackView(views: [minIcon, brightnessSlider, maxIcon])
        sliderRow.orientation = .horizontal
        sliderRow.alignment = .centerY
        sliderRow.spacing = 8

        lastSourceLabel.font = .systemFont(ofSize: 10.5)
        lastSourceLabel.textColor = .tertiaryLabelColor
        lastSourceLabel.lineBreakMode = .byTruncatingTail

        let section = NSStackView(views: [labelRow, sliderRow, lastSourceLabel])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6

        labelRow.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        sliderRow.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func buildDisplaysSection() -> NSView {
        let header = NSTextField(labelWithString: "Displays")
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = .secondaryLabelColor

        displaysStack.orientation = .vertical
        displaysStack.alignment = .leading
        displaysStack.spacing = 5

        singleDisplayHint.font = .systemFont(ofSize: 10.5)
        singleDisplayHint.textColor = .tertiaryLabelColor

        let section = NSStackView(views: [header, displaysStack, singleDisplayHint])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 5
        displaysStack.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func buildSettingsSection() -> NSView {
        syncSwitch.controlSize = .small
        syncSwitch.target = self
        syncSwitch.action = #selector(syncToggled(_:))
        let syncRow = makeToggleRow(title: "Auto-Sync Brightness", toggle: syncSwitch)

        loginSwitch.controlSize = .small
        loginSwitch.target = self
        loginSwitch.action = #selector(loginToggled(_:))
        let loginRow = makeToggleRow(title: "Open at Login", toggle: loginSwitch)

        fillSwitch.controlSize = .small
        fillSwitch.target = self
        fillSwitch.action = #selector(fillToggled(_:))
        let fillRow = makeToggleRow(title: "Fill Laptop Windows on Connect", toggle: fillSwitch)
        fillRow.toolTip = "When a monitor connects, resize Brave and the active laptop window to fill the laptop screen."

        accessibilityButton.bezelStyle = .inline
        accessibilityButton.isBordered = false
        accessibilityButton.font = .systemFont(ofSize: 11)
        accessibilityButton.contentTintColor = .controlAccentColor
        accessibilityButton.target = self
        accessibilityButton.action = #selector(openAccessibilitySettings(_:))

        approvalButton.bezelStyle = .inline
        approvalButton.isBordered = false
        approvalButton.font = .systemFont(ofSize: 11)
        approvalButton.contentTintColor = .controlAccentColor
        approvalButton.target = self
        approvalButton.action = #selector(openLoginSettings(_:))

        loginErrorLabel.font = .systemFont(ofSize: 10.5)
        loginErrorLabel.textColor = .systemRed

        conflictLabel.font = .systemFont(ofSize: 10.5)
        conflictLabel.textColor = .systemOrange
        conflictLabel.preferredMaxLayoutWidth = 260

        let section = NSStackView(views: [syncRow, loginRow, fillRow, accessibilityButton, approvalButton, loginErrorLabel, conflictLabel])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 7
        syncRow.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        loginRow.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        fillRow.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    private func buildFooterRow() -> NSView {
        let syncNowButton = NSButton(title: "Sync Now", target: self, action: #selector(syncNowClicked(_:)))
        syncNowButton.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        syncNowButton.imagePosition = .imageLeading
        syncNowButton.bezelStyle = .rounded
        syncNowButton.controlSize = .small

        let quitButton = NSButton(title: "Quit", target: self, action: #selector(quitClicked(_:)))
        quitButton.isBordered = false
        quitButton.controlSize = .small
        quitButton.font = .systemFont(ofSize: 12)
        quitButton.contentTintColor = .secondaryLabelColor

        let setupButton = NSButton(title: "Setup…", target: self, action: #selector(setupClicked(_:)))
        setupButton.isBordered = false
        setupButton.controlSize = .small
        setupButton.font = .systemFont(ofSize: 12)
        setupButton.contentTintColor = .secondaryLabelColor

        let row = NSStackView(views: [syncNowButton, NSView(), setupButton, quitButton])
        row.orientation = .horizontal
        row.alignment = .centerY
        return row
    }

    // MARK: - Binding & Refresh

    private func bindState() {
        coordinator.$displays
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)

        coordinator.$targetBrightness
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)

        coordinator.$syncEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)

        coordinator.$lastSourceName
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)

        loginItemManager.$isEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)

        loginItemManager.$requiresApproval
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)

        loginItemManager.$lastError
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshUI() }
            .store(in: &cancellables)
    }

    private func refreshUI() {
        let enabled = coordinator.syncEnabled
        headerIcon.image = NSImage(
            systemSymbolName: enabled ? "flashlight.on.fill" : "flashlight.off.fill",
            accessibilityDescription: nil
        )
        headerIcon.contentTintColor = enabled ? .controlAccentColor : .secondaryLabelColor

        if !enabled {
            statusBadge.stringValue = "Paused"
            statusBadge.textColor = .secondaryLabelColor
            statusBadgeContainer.layer?.backgroundColor = NSColor.secondaryLabelColor.withAlphaComponent(0.14).cgColor
        } else if coordinator.displays.count >= 2 {
            statusBadge.stringValue = "Synced"
            statusBadge.textColor = .systemGreen
            statusBadgeContainer.layer?.backgroundColor = NSColor.systemGreen.withAlphaComponent(0.15).cgColor
        } else {
            statusBadge.stringValue = "Ready"
            statusBadge.textColor = .controlAccentColor
            statusBadgeContainer.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.14).cgColor
        }

        if !isDraggingSlider {
            brightnessSlider.doubleValue = Double(coordinator.targetBrightness)
        }
        let pct = Int((brightnessSlider.doubleValue * 100).rounded())
        percentLabel.stringValue = "\(pct)%"

        if let source = coordinator.lastSourceName, !source.isEmpty {
            lastSourceLabel.stringValue = "Last set from \(source)"
            lastSourceLabel.isHidden = false
        } else {
            lastSourceLabel.isHidden = true
        }

        rebuildDisplayRows()

        syncSwitch.state = enabled ? .on : .off
        loginSwitch.state = loginItemManager.isEnabled ? .on : .off
        approvalButton.isHidden = !loginItemManager.requiresApproval

        if let error = loginItemManager.lastError, !error.isEmpty {
            loginErrorLabel.stringValue = error
            loginErrorLabel.isHidden = false
        } else {
            loginErrorLabel.isHidden = true
        }

        conflictLabel.isHidden = !Self.isMonitorControlSyncEnabled()

        fillSwitch.state = windowFiller.isEnabled ? .on : .off
        accessibilityButton.isHidden = !windowFiller.isEnabled || WindowFiller.hasAccessibility
    }

    /// MonitorControl's own brightness sync fights ours (it copies deltas back and forth).
    private static func isMonitorControlSyncEnabled() -> Bool {
        let domain = "app.monitorcontrol.MonitorControl" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue("enableBrightnessSync" as CFString, domain) else { return false }
        return (value as? Bool) ?? ((value as? NSNumber)?.boolValue ?? false)
    }

    private func rebuildDisplayRows() {
        let currentKeys = coordinator.displays.map { "\($0.id)-\($0.descriptor.name)-\($0.descriptor.isBuiltIn)" }

        if currentKeys == renderedDisplayKeys {
            for status in coordinator.displays {
                let level = Int((status.brightness * 100).rounded())
                displayRowPercentLabels[status.id]?.stringValue = "\(level)%"
            }
            singleDisplayHint.isHidden = coordinator.displays.count != 1
            return
        }

        renderedDisplayKeys = currentKeys
        displayRowPercentLabels.removeAll()

        for view in displaysStack.arrangedSubviews {
            displaysStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }

        for status in coordinator.displays {
            let iconName = status.descriptor.isBuiltIn ? "laptopcomputer" : "display"
            let icon = makeSymbolView(iconName, pointSize: 12.5, color: .secondaryLabelColor)

            let nameLabel = NSTextField(labelWithString: status.descriptor.name)
            nameLabel.font = .systemFont(ofSize: 12)
            nameLabel.lineBreakMode = .byTruncatingTail

            let level = Int((status.brightness * 100).rounded())
            let pctLabel = NSTextField(labelWithString: "\(level)%")
            pctLabel.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            pctLabel.textColor = .secondaryLabelColor
            pctLabel.setContentHuggingPriority(.required, for: .horizontal)
            displayRowPercentLabels[status.id] = pctLabel

            let row = NSStackView(views: [icon, nameLabel, NSView(), pctLabel])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 7
            displaysStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: displaysStack.widthAnchor).isActive = true
        }

        singleDisplayHint.isHidden = coordinator.displays.count != 1
    }

    // MARK: - Actions

    @objc private func sliderChanged(_ sender: NSSlider) {
        if let event = NSApp.currentEvent {
            isDraggingSlider = event.type != .leftMouseUp
        }
        let value = Float(sender.doubleValue)
        percentLabel.stringValue = "\(Int((value * 100).rounded()))%"
        coordinator.setBrightnessManually(value)
    }

    @objc private func setupClicked(_ sender: Any?) {
        onOpenSetup()
    }

    @objc private func fillToggled(_ sender: NSSwitch) {
        windowFiller.isEnabled = (sender.state == .on)
        refreshUI()
    }

    @objc private func openAccessibilitySettings(_ sender: Any?) {
        WindowFiller.requestAccessibility(prompt: true)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func syncToggled(_ sender: NSSwitch) {
        coordinator.syncEnabled = (sender.state == .on)
    }

    @objc private func loginToggled(_ sender: NSSwitch) {
        loginItemManager.setEnabled(sender.state == .on)
    }

    @objc private func openLoginSettings(_ sender: Any?) {
        loginItemManager.openSystemLoginItemsSettings()
    }

    @objc private func syncNowClicked(_ sender: Any?) {
        coordinator.syncAllToLastBrightness()
    }

    @objc private func quitClicked(_ sender: Any?) {
        onQuit()
    }

    // MARK: - UI Helpers

    private func makeToggleRow(title: String, toggle: NSSwitch) -> NSView {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 12)
        let row = NSStackView(views: [label, NSView(), toggle])
        row.orientation = .horizontal
        row.alignment = .centerY
        return row
    }

    private func makeSymbolView(_ name: String, pointSize: CGFloat, color: NSColor) -> NSImageView {
        let iv = NSImageView()
        iv.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)
        iv.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: pointSize, weight: .medium)
        iv.contentTintColor = color
        iv.setContentHuggingPriority(.required, for: .horizontal)
        iv.widthAnchor.constraint(equalToConstant: 16).isActive = true
        return iv
    }

    private func makeSeparator() -> NSBox {
        let box = NSBox()
        box.boxType = .separator
        return box
    }
}
