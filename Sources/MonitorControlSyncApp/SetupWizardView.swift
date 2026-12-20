import AppKit
import MonitorControlSyncCore
import SwiftUI

/// First-run setup, laid out like Harness Sync's onboarding (540×580, icon header, step body,
/// Back / Continue footer). Designs: "Setup — …" artboards in the Paper file "Monitor Control Sync Design".
struct SetupWizardView: View {
    @ObservedObject var settings: AppSettingsModel
    @ObservedObject var coordinator: SyncCoordinator
    @State var step: Int
    let onFinish: () -> Void

    private let lastStep = 3

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(nsImage: BrandMark.appIconImage(size: 44))
                    .resizable()
                    .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Welcome to Monitor Control Sync")
                        .font(.title2)
                        .fontWeight(.bold)
                    Text("Your laptop and monitor, always at the same brightness.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 24)
            .padding(.top, 18)
            .padding(.bottom, 12)

            Divider()

            Group {
                switch step {
                case 0: welcomeStep
                case 1: windowsStep
                case 2: monitorControlStep
                default: finishStep
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Divider()

            HStack(spacing: 10) {
                if step > 0 {
                    Button("Back") { withAnimation(.easeInOut(duration: 0.2)) { step -= 1 } }
                        .buttonStyle(PaperWhiteButtonStyle())
                }
                Spacer()
                pageDots
                Spacer()
                if step < lastStep {
                    Button("Continue") { withAnimation(.easeInOut(duration: 0.2)) { step += 1 } }
                        .buttonStyle(PaperProminentButtonStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Finish Setup", action: onFinish)
                        .buttonStyle(PaperProminentButtonStyle())
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 14)
            .padding(.bottom, 22)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 540, height: 580)
        .onAppear { settings.startLiveRefresh() }
        .onDisappear { settings.stopLiveRefresh() }
    }

    private var pageDots: some View {
        HStack(spacing: 6) {
            ForEach(0...lastStep, id: \.self) { index in
                Capsule()
                    .fill(index == step ? Paper.accent : Color.primary.opacity(0.18))
                    .frame(width: index == step ? 16 : 6, height: 6)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: step)
    }

    // MARK: Steps

    private var welcomeStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Brightness That Follows You")
                .font(.title3)
                .fontWeight(.bold)
            PaperCard {
                VStack(alignment: .leading, spacing: 14) {
                    featureRow("arrow.triangle.2.circlepath", "Last Level Wins",
                               "Change brightness on either screen with keys, Control Center or MonitorControl, and the other follows instantly.")
                    featureRow("display", "Matched the Moment You Connect",
                               "Plug in, wake or open the lid and both screens jump to your last level. True Tone warms up once, without flicker.")
                    featureRow("powerplug", "No Dimming When You Unplug",
                               "Your MacBook stays at the brightness it had, even when macOS tries to dim it.")
                    featureRow("lock.shield", "100% Private & Local",
                               "No network, accounts or telemetry. Everything runs on your Mac.")
                }
            }
            Text("Setup takes under a minute. Next, choose how windows behave when you connect a monitor.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private var windowsStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Fill Laptop Windows on Connect?",
                      "When you plug in a monitor, macOS moves the Dock but leaves laptop windows squeezed, with a gap at the bottom.")
            PaperCard {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: "macwindow")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(Paper.accent)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Fill Brave and the active window").font(.system(size: 14, weight: .semibold))
                        Text("Resizes them to the whole laptop screen about a second after you connect.")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Toggle("", isOn: Binding(get: { settings.fillWindowsEnabled }, set: { settings.fillWindowsEnabled = $0 }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
            if settings.fillWindowsEnabled {
                PaperCard {
                    HStack {
                        Text(WindowFiller.permissionName).font(.system(size: 14, weight: .semibold))
                        Spacer()
                        if settings.accessibilityAllowed {
                            StatusPill(text: "Allowed", color: Paper.success)
                        } else {
                            StatusPill(text: "Action Required", color: Paper.warning)
                        }
                    }
                    Text(settings.windowControlAccessDetail)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if !settings.accessibilityAllowed {
                        Button(settings.windowControlAccessButtonTitle) { settings.requestAccessibility() }
                            .buttonStyle(PaperWhiteButtonStyle())
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: settings.fillWindowsEnabled)
    }

    private var monitorControlStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("Works Alongside MonitorControl",
                      settings.monitorControlInstalled
                        ? "Two MonitorControl settings fight with syncing. Turning them off keeps its keys, sliders and volume working."
                        : "MonitorControl isn't installed, so there's nothing to change here.")
            if settings.monitorControlInstalled {
                PaperCard(padding: 0) {
                    VStack(spacing: 0) {
                        checkRow(
                            done: !settings.monitorControlSyncOn,
                            required: true,
                            title: settings.monitorControlSyncOn ? "Turn off \"Sync brightness\"" : "\"Sync brightness\" is off",
                            detail: "MonitorControl's own sync copies changes between screens and can push both down to black.",
                            action: settings.turnOffMonitorControlSync
                        )
                        Divider().padding(.horizontal, 16)
                        checkRow(
                            done: !settings.monitorControlCombinedDimmingOn,
                            required: false,
                            title: settings.monitorControlCombinedDimmingOn ? "Combined dimming" : "Combined dimming is off",
                            detail: "Rewrites the monitor's colors on connect, which can cause a flicker. When off, the darkest level is the monitor's own minimum.",
                            action: settings.turnOffMonitorControlCombinedDimming
                        )
                    }
                }
                HStack(spacing: 6) {
                    if settings.changingMonitorControl {
                        ProgressView()
                            .controlSize(.small)
                    }
                    Text(settings.changingMonitorControl
                         ? "Updating MonitorControl…"
                         : "MonitorControl restarts for a moment when a setting is changed.")
                }
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
        }
    }

    private var finishStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            stepTitle("You're All Set",
                      "Monitor Control Sync lives in your menu bar. Reopen this setup any time from Setup… in its menu.")
            PaperCard(padding: 0) {
                VStack(spacing: 0) {
                    checkboxRow("Start at Login", "Sync brightness from the moment you log in.",
                                Binding(get: { settings.startAtLogin }, set: { settings.startAtLogin = $0 }))
                    Divider().padding(.horizontal, 16)
                    checkboxRow("Smooth True Tone on Connect", "Warm the monitor's color up once instead of warm, cool, warm.",
                                Binding(get: { settings.smoothTrueToneEnabled }, set: { settings.smoothTrueToneEnabled = $0 }))
                }
            }
            if settings.loginItemManager.requiresApproval {
                Button("Approve in Login Items Settings…") { settings.openLoginItemsSettings() }
                    .buttonStyle(PaperWhiteButtonStyle())
            }
            HStack(spacing: 10) {
                Image(systemName: coordinator.displays.count >= 2 ? "checkmark.circle.fill" : "info.circle")
                    .font(.system(size: 16))
                    .foregroundStyle(coordinator.displays.count >= 2 ? Paper.success : Paper.accent)
                Group {
                    if coordinator.displays.count >= 2 {
                        Text("Both screens are synced at ") + Text("\(Int((coordinator.targetBrightness * 100).rounded()))%").bold().monospacedDigit()
                    } else {
                        Text("Connect a monitor and it will match your laptop.")
                    }
                }
                .font(.system(size: 12.5))
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor).opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.05), lineWidth: 1))
        }
    }

    // MARK: Pieces

    private func stepTitle(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title3).fontWeight(.bold)
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func featureRow(_ icon: String, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(Paper.accent)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .semibold))
                Text(description)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func checkRow(done: Bool, required: Bool, title: String, detail: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: done ? "checkmark.circle.fill" : (required ? "exclamationmark.circle.fill" : "circle.dashed"))
                .font(.system(size: 17))
                .foregroundStyle(done ? Paper.success : (required ? Paper.warning : Paper.accent))
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title).font(.system(size: 14, weight: .semibold))
                    if !done && !required {
                        Text("· Recommended").font(.system(size: 14, weight: .medium)).foregroundStyle(Paper.accent)
                    }
                }
                Text(detail)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Group {
                if !done {
                    Button("Turn Off", action: action)
                        .buttonStyle(PaperPillButtonStyle(tintColor: required ? Paper.warning : Paper.accent))
                        .disabled(settings.changingMonitorControl)
                }
            }
            .frame(width: 76, alignment: .trailing)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func checkboxRow(_ title: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.checkbox)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 14, weight: .medium))
                Text(detail).font(.system(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// Hosts `SetupWizardView` in a titled window.
final class SetupWindowController: NSWindowController, NSWindowDelegate {
    private let settings: AppSettingsModel
    private let coordinator: SyncCoordinator

    init(settings: AppSettingsModel, coordinator: SyncCoordinator) {
        self.settings = settings
        self.coordinator = coordinator
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 540, height: 580),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Welcome to Monitor Control Sync"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Opens at the first step that needs attention (or the start on first run).
    func present() {
        settings.refresh()
        let step: Int
        if !settings.hasCompletedSetup {
            step = 0
        } else if settings.accessibilityNeeded {
            step = 1
        } else if settings.monitorControlConflict {
            step = 2
        } else {
            step = 0
        }
        window?.contentViewController = NSHostingController(
            rootView: SetupWizardView(settings: settings, coordinator: coordinator, step: step) { [weak self] in
                self?.finish()
            }
        )
        NSApp.activate(ignoringOtherApps: true)
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func finish() {
        settings.hasCompletedSetup = true
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        settings.hasCompletedSetup = true
        settings.stopLiveRefresh()
    }
}
