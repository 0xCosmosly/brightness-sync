import AppKit
import MonitorControlSyncCore
import SwiftUI

/// Menu bar popover. Layout follows the "Menu Popover" artboard in the Paper file
/// "Monitor Control Sync Design" and the Harness Sync popover conventions (340pt wide, 20pt inset).
struct PopoverView: View {
    @ObservedObject var coordinator: SyncCoordinator
    @ObservedObject var settings: AppSettingsModel
    let onOpenSetup: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            sliderRow
            displaysSection
            if let warning = warningRow {
                warning
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
            }
            Divider()
            togglesSection
            Divider()
            footer
        }
        .frame(width: 340)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.001))
    }

    // MARK: Header

    private var percent: Int { Int((coordinator.targetBrightness * 100).rounded()) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(percent)%")
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                    .monospacedDigit()
                Text("brightness")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                statusPill
                    .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
            }
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Text(subtitle(now: context.date))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    @ViewBuilder private var statusPill: some View {
        if !coordinator.syncEnabled {
            StatusPill(text: "Paused", color: Color(nsColor: .secondaryLabelColor))
        } else if coordinator.displays.count >= 2 {
            StatusPill(text: "Synced", color: Paper.success)
        } else {
            StatusPill(text: "Ready", color: Paper.accent)
        }
    }

    private func subtitle(now: Date) -> String {
        guard let source = coordinator.lastSourceName, !source.isEmpty else {
            return coordinator.displays.count >= 2 ? "Both screens match" : "Connect a monitor to start syncing"
        }
        let name = source == "Built-in Retina Display" ? "MacBook" : source
        guard let updated = coordinator.lastUpdatedAt else { return "Last set on \(name)" }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        let ago = now.timeIntervalSince(updated) < 45 ? "just now" : formatter.localizedString(for: updated, relativeTo: now)
        return "Last set on \(name) · \(ago)"
    }

    // MARK: Slider + displays

    private var sliderRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "sun.min")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
            Slider(
                value: Binding(
                    get: { Double(coordinator.targetBrightness) },
                    set: { coordinator.setBrightnessManually(Float($0)) }
                ),
                in: 0...1
            )
            .controlSize(.small)
            Image(systemName: "sun.max")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private var displaysSection: some View {
        VStack(spacing: 8) {
            ForEach(coordinator.displays) { status in
                displayRow(status)
            }
            if coordinator.displays.count < 2 {
                Text("Connect a monitor and it will match this level.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 14)
    }

    private func displayRow(_ status: DisplayStatus) -> some View {
        let name = status.descriptor.isBuiltIn ? "MacBook" : status.descriptor.name
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                IconTile(systemName: status.descriptor.isBuiltIn ? "laptopcomputer" : "display")
                Text(name)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(Int((status.brightness * 100).rounded()))%")
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
            }
            LevelBar(value: Double(status.brightness))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Paper.rowFill))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.05), lineWidth: 1))
    }

    // MARK: Warnings

    private var warningRow: AnyView? {
        if settings.monitorControlConflict {
            return AnyView(warning(
                title: "MonitorControl's \"Sync brightness\" is on",
                detail: "It fights syncing and can dim both screens.",
                action: "Fix…"
            ))
        }
        if settings.accessibilityNeeded {
            return AnyView(warning(
                title: "\(WindowFiller.shortPermissionName) needed",
                detail: "Required to fill laptop windows on connect.",
                action: "Allow…"
            ))
        }
        return nil
    }

    private func warning(title: String, detail: String, action: String) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 16))
                .foregroundStyle(Paper.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12.5, weight: .semibold))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button(action, action: onOpenSetup)
                .buttonStyle(PaperPillButtonStyle(tintColor: Paper.warning))
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Paper.warning.opacity(0.08)))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Paper.warning.opacity(0.2), lineWidth: 1))
    }

    // MARK: Toggles

    private var togglesSection: some View {
        VStack(spacing: 0) {
            toggleRow(
                title: "Auto-Sync Brightness",
                detail: "Keep both screens at the last level you set",
                isOn: Binding(get: { coordinator.syncEnabled }, set: { coordinator.syncEnabled = $0 })
            )
            Divider().padding(.leading, 0)
            toggleRow(
                title: "Fill Laptop Windows on Connect",
                detail: "Fill the Dock gap after connecting",
                isOn: Binding(get: { settings.fillWindowsEnabled }, set: { settings.fillWindowsEnabled = $0 })
            )
            Divider()
            toggleRow(
                title: "Smooth True Tone on Connect",
                detail: "Warm the monitor's color up once",
                isOn: Binding(get: { settings.smoothTrueToneEnabled }, set: { settings.smoothTrueToneEnabled = $0 })
            )
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 4)
    }

    private func toggleRow(title: String, detail: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium))
                Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .padding(.vertical, 9)
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                coordinator.syncAllToLastBrightness()
            } label: {
                Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(PaperWhiteButtonStyle())
            Spacer()
            Button("Setup…", action: onOpenSetup).buttonStyle(PaperQuietButtonStyle())
            Button("Quit", action: onQuit).buttonStyle(PaperQuietButtonStyle())
        }
        .padding(.horizontal, 20)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background(Paper.rowFill)
    }
}
