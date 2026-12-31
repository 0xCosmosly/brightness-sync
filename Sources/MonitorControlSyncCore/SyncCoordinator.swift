import Combine
import CoreGraphics
import Foundation

public final class SyncCoordinator: ObservableObject {
    @Published public private(set) var displays: [DisplayStatus] = []
    @Published public private(set) var targetBrightness: Float
    @Published public private(set) var lastSourceName: String?
    @Published public private(set) var lastUpdatedAt: Date?
    @Published public private(set) var isUserAdjustmentActive: Bool = false
    @Published public var syncEnabled: Bool {
        didSet {
            guard syncEnabled != oldValue else { return }
            store.syncEnabled = syncEnabled
            if syncEnabled {
                syncAllToLastBrightness()
            } else {
                activeRamps.removeAll()
            }
        }
    }

    private struct TrackedDisplay {
        var descriptor: DisplayDescriptor
        var lastKnownBrightness: Float
        var suppressUntil: Date
        var lastReadAt: Date
        var lastWrittenTarget: Float?
        var settledAfterWrite: Float?
        /// Slow auto-brightness drift in progress (small steps from the display's own light sensor).
        var autoDriftStartedAt: Date?
        var lastDriftAt: Date?
        /// Follow-up steps of a user change (key ramp, slider drag) keep counting as user input until this time.
        var userActiveUntil: Date = .distantPast
    }

    private struct PendingConnectState {
        var deadline: Date
        var settledHits: Int
    }

    private struct TargetRecord {
        var timestamp: Date
        var value: Float
        var sourceName: String?
    }

    private struct ActiveRamp {
        var display: DisplayDescriptor
        var startValue: Float
        var targetValue: Float
        var startedAt: Date
        var duration: TimeInterval
        var generation: Int
    }

    private let backend: BrightnessBackend
    private let store: BrightnessStore
    private let now: () -> Date
    private let scheduleAfter: (TimeInterval, @escaping () -> Void) -> Void
    private let smoothTransitions: Bool

    private var tracked: [CGDirectDisplayID: TrackedDisplay] = [:]
    private var pendingConnect: [CGDirectDisplayID: PendingConnectState] = [:]
    private var activeRamps: [CGDirectDisplayID: ActiveRamp] = [:]
    private var rampGeneration: Int = 0
    private var preserveBrightnessUntil: Date = .distantPast
    private var lastReconcileAt: Date = .distantPast
    /// Recent target brightness changes, used to roll back any dim macOS (or another app)
    /// applied in the moments before an unplug was detected.
    private var targetHistory: [TargetRecord] = []
    /// Set while the displays are asleep; brightness readings are ignored until wake.
    private var asleepSince: Date?
    private var hasStarted = false

    private let changeThreshold: Float = 0.005
    /// A change at least this big between two polls is the user (keys, slider); smaller steps are auto-brightness.
    private let userJumpThreshold: Float = 0.025
    private let userActiveWindow: TimeInterval = 1.0
    /// Smooth transition timings for DisplayServices displays.
    private let rampStepInterval: TimeInterval = 1.0 / 60.0
    private let userRampDuration: TimeInterval = 0.22
    private let autoDriftRampDuration: TimeInterval = 0.75
    private let minimumRampDelta: Float = 0.005
    /// Auto-brightness drift is synced once the display has been still this long (or after autoMaxWait).
    private let autoSettleDelay: TimeInterval = 1.5
    private let autoMaxWait: TimeInterval = 5.0
    private let spreadTolerance: Float = 0.015
    private let quantizationTolerance: Float = 0.025
    private let settledTolerance: Float = 0.008
    private let writeCooldown: TimeInterval = 1.0
    private let reconcileCooldown: TimeInterval = 3.0
    private let connectMaxWait: TimeInterval = 5.2
    private let unplugPreserveWindow: TimeInterval = 5.0
    private let unplugRollbackWindow: TimeInterval = 2.0
    private let unplugEnforceDelays: [TimeInterval] = [0.15, 0.4, 0.75, 1.2, 2.0, 3.0, 4.0, 4.9]
    /// Other apps (e.g. MonitorControl) re-initialize displays ~3s after wake, so hold longer than that.
    private let wakeHoldWindow: TimeInterval = 8.0
    private let wakeEnforceDelays: [TimeInterval] = [0.3, 0.8, 1.5, 2.5, 3.2, 3.8, 4.5, 5.5, 6.5, 7.8]
    /// Readings at or below this are treated as a display fading off, never as a brightness to sync or save.
    private let minimumSyncableBrightness: Float = 0.01
    private let targetHistoryRetention: TimeInterval = 30.0
    private let ddcPollInterval: TimeInterval = 3.0

    public init(
        backend: BrightnessBackend,
        store: BrightnessStore = UserDefaultsBrightnessStore(),
        smoothTransitions: Bool = true,
        now: @escaping () -> Date = Date.init,
        scheduleAfter: @escaping (TimeInterval, @escaping () -> Void) -> Void = { delay, block in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: block)
        }
    ) {
        self.backend = backend
        self.store = store
        self.smoothTransitions = smoothTransitions
        self.now = now
        self.scheduleAfter = scheduleAfter
        self.targetBrightness = store.lastBrightness ?? 0.5
        self.lastSourceName = store.lastSourceName
        self.lastUpdatedAt = store.lastUpdatedAt
        self.syncEnabled = store.syncEnabled
        if let saved = store.lastBrightness {
            targetHistory = [TargetRecord(timestamp: .distantPast, value: saved, sourceName: store.lastSourceName)]
        }
    }

    public func start() {
        let currentDisplays = backend.controllableDisplays()
        let timestamp = now()

        var readings: [(DisplayDescriptor, Float)] = []
        for display in currentDisplays {
            if let value = backend.readBrightness(for: display) {
                readings.append((display, value))
            }
        }

        if let saved = store.lastBrightness {
            if currentDisplays.count <= 1, let onlyReading = readings.first {
                // Single display at launch: adopt its current brightness so login doesn't jolt the laptop screen.
                recordTargetBrightness(onlyReading.1, sourceName: onlyReading.0.name, at: timestamp)
                tracked[onlyReading.0.id] = TrackedDisplay(
                    descriptor: onlyReading.0,
                    lastKnownBrightness: onlyReading.1,
                    suppressUntil: timestamp,
                    lastReadAt: timestamp
                )
            } else {
                // Multiple displays already connected at launch: align all to the last saved brightness.
                targetBrightness = saved
                for display in currentDisplays {
                    let initialVal = readings.first(where: { $0.0.id == display.id })?.1 ?? saved
                    tracked[display.id] = TrackedDisplay(
                        descriptor: display,
                        lastKnownBrightness: initialVal,
                        suppressUntil: timestamp,
                        lastReadAt: timestamp
                    )
                }
                if syncEnabled {
                    applyTargetToDisplays(currentDisplays, target: saved, cooldown: writeCooldown, at: timestamp)
                }
            }
        } else if let seed = readings.first(where: { $0.0.isBuiltIn }) ?? readings.first {
            recordTargetBrightness(seed.1, sourceName: seed.0.name, at: timestamp)
            for (display, value) in readings {
                tracked[display.id] = TrackedDisplay(
                    descriptor: display,
                    lastKnownBrightness: value,
                    suppressUntil: timestamp,
                    lastReadAt: timestamp
                )
            }
            if syncEnabled && currentDisplays.count > 1 {
                applyTargetToDisplays(currentDisplays, target: seed.1, cooldown: writeCooldown, at: timestamp)
            }
        }

        hasStarted = true
        publishDisplays(from: currentDisplays, readings: Dictionary(uniqueKeysWithValues: readings.map { ($0.0.id, $0.1) }))
    }

    public func poll() {
        if !hasStarted {
            start()
            return
        }

        let currentDisplays = backend.controllableDisplays()
        let currentIDs = Set(currentDisplays.map(\.id))
        let timestamp = now()

        // Drop disconnected displays and check if an external display was unplugged.
        var removedExternal = false
        for existingID in Array(tracked.keys) where !currentIDs.contains(existingID) {
            if let removed = tracked.removeValue(forKey: existingID), !removed.descriptor.isBuiltIn {
                removedExternal = true
            }
            pendingConnect.removeValue(forKey: existingID)
            activeRamps.removeValue(forKey: existingID)
        }

        if removedExternal {
            beginPreserveBrightnessOnUnplug(currentDisplays: currentDisplays, at: timestamp)
        }

        // Clean up expired pending connect entries.
        for (id, pending) in pendingConnect where timestamp >= pending.deadline {
            pendingConnect.removeValue(forKey: id)
        }

        // First pass: detect newly connected displays before reading user edits on existing displays.
        let newlyConnected = currentDisplays.filter { tracked[$0.id] == nil }
        if !newlyConnected.isEmpty {
            handleNewDisplaysConnected(newlyConnected, allDisplays: currentDisplays, at: timestamp)
        }

        // A user dimming both screens right after wake changes the built-in and external displays
        // together. Treat that as intentional and end the post-wake hold; otherwise the hold snaps
        // both displays straight back up (especially when the saved target is already 100%).
        if syncEnabled, timestamp < preserveBrightnessUntil {
            let target = store.lastBrightness ?? targetBrightness
            if isLockstepUserDim(currentDisplays: currentDisplays, target: target, at: timestamp) {
                preserveBrightnessUntil = .distantPast
                pendingConnect.removeAll()
            }
        }

        // Second pass: read existing displays and detect user-initiated brightness changes.
        var latestReadings: [CGDirectDisplayID: Float] = [:]
        var changedSource: (DisplayDescriptor, Float)?
        let inUnplugPreserve = timestamp < preserveBrightnessUntil

        for display in currentDisplays {
            guard var state = tracked[display.id] else { continue }
            state.descriptor = display

            let isDDC = display.transport == .ddc
            let shouldSkipDDCRead = isDDC && timestamp.timeIntervalSince(state.lastReadAt) < ddcPollInterval

            if shouldSkipDDCRead {
                latestReadings[display.id] = state.lastKnownBrightness
                tracked[display.id] = state
                continue
            }

            guard let current = backend.readBrightness(for: display) else {
                latestReadings[display.id] = state.lastKnownBrightness
                tracked[display.id] = state
                continue
            }

            state.lastReadAt = timestamp
            latestReadings[display.id] = current

            // Handle displays still initializing after connect/wake.
            if var pending = pendingConnect[display.id] {
                let target = store.lastBrightness ?? targetBrightness
                if abs(current - target) <= settledTolerance {
                    pending.settledHits += 1
                    state.lastKnownBrightness = current
                    if pending.settledHits >= 2 {
                        pendingConnect.removeValue(forKey: display.id)
                    } else {
                        pendingConnect[display.id] = pending
                    }
                } else {
                    pending.settledHits = 0
                    pendingConnect[display.id] = pending
                    if syncEnabled && timestamp >= state.suppressUntil {
                        _ = backend.writeBrightness(target, to: display)
                        state.lastKnownBrightness = target
                        state.lastWrittenTarget = target
                        state.settledAfterWrite = nil
                        state.suppressUntil = timestamp.addingTimeInterval(0.6)
                        latestReadings[display.id] = target
                    }
                }
                tracked[display.id] = state
                continue
            }

            // While preserving laptop brightness right after unplugging power/display, snap back any dim.
            // Raising brightness is treated as the user's choice: it ends the hold and syncs normally.
            if inUnplugPreserve && syncEnabled && timestamp < preserveBrightnessUntil,
               let preservedTarget = store.lastBrightness {
                if current < preservedTarget - settledTolerance {
                    _ = backend.writeBrightness(preservedTarget, to: display)
                    state.lastKnownBrightness = preservedTarget
                    state.lastWrittenTarget = preservedTarget
                    state.settledAfterWrite = nil
                    state.suppressUntil = timestamp.addingTimeInterval(0.45)
                    latestReadings[display.id] = preservedTarget
                    tracked[display.id] = state
                    continue
                } else if current > preservedTarget + settledTolerance {
                    preserveBrightnessUntil = .distantPast
                    state.suppressUntil = timestamp
                } else {
                    state.lastKnownBrightness = current
                    tracked[display.id] = state
                    continue
                }
            }

            if timestamp < state.suppressUntil {
                if abs(current - state.lastKnownBrightness) <= quantizationTolerance {
                    state.lastKnownBrightness = current
                    if state.lastWrittenTarget != nil {
                        state.settledAfterWrite = current
                    }
                }
                tracked[display.id] = state
                continue
            }

            // Displays asleep or fading off: don't treat their readings as user changes.
            if asleepSince != nil || current <= minimumSyncableBrightness {
                tracked[display.id] = state
                continue
            }

            let delta = abs(current - state.lastKnownBrightness)
            if delta >= changeThreshold && (delta >= userJumpThreshold || timestamp < state.userActiveUntil) {
                // User change (brightness keys, Control Center or MonitorControl slider): sync right away.
                state.lastKnownBrightness = current
                state.lastWrittenTarget = nil
                state.settledAfterWrite = nil
                state.autoDriftStartedAt = nil
                state.lastDriftAt = nil
                state.userActiveUntil = timestamp.addingTimeInterval(userActiveWindow)
                tracked[display.id] = state
                if changedSource == nil {
                    changedSource = (display, current)
                }
            } else if delta >= changeThreshold {
                // Auto-brightness drift: wait for it to settle before syncing (see settleAutoDrift).
                state.lastKnownBrightness = current
                state.lastWrittenTarget = nil
                state.settledAfterWrite = nil
                if state.autoDriftStartedAt == nil {
                    state.autoDriftStartedAt = timestamp
                }
                state.lastDriftAt = timestamp
                tracked[display.id] = state
            } else {
                tracked[display.id] = state
            }
        }

        if let (sourceDisplay, newValue) = changedSource {
            recordTargetBrightness(newValue, sourceName: sourceDisplay.name, at: timestamp)
            if syncEnabled {
                let others = currentDisplays.filter { $0.id != sourceDisplay.id }
                applyTargetToDisplays(
                    others,
                    target: newValue,
                    cooldown: writeCooldown,
                    at: timestamp,
                    rampDuration: userRampDuration
                )
                for other in others {
                    latestReadings[other.id] = newValue
                }
            }
        } else if pendingConnect.isEmpty && !inUnplugPreserve {
            settleAutoDrift(currentDisplays: currentDisplays, readings: &latestReadings, at: timestamp)
            if syncEnabled && currentDisplays.count >= 2 {
                reconcileDriftIfNeeded(currentDisplays: currentDisplays, readings: &latestReadings, at: timestamp)
            }
        }

        let activeNow = tracked.values.contains { timestamp < $0.userActiveUntil }
        if activeNow != isUserAdjustmentActive {
            isUserAdjustmentActive = activeNow
        }

        publishDisplays(from: currentDisplays, readings: latestReadings)
    }

    public func handleTopologyChange() {
        poll()
    }

    public func handlePowerSourceChange() {
        if !hasStarted {
            start()
            return
        }
        let currentDisplays = backend.controllableDisplays()
        let timestamp = now()
        beginPreserveBrightnessOnUnplug(currentDisplays: currentDisplays, at: timestamp)
        poll()
    }

    public func handleSleep() {
        guard hasStarted, asleepSince == nil else { return }
        activeRamps.removeAll()
        asleepSince = now()
    }

    public func handleWake() {
        if !hasStarted {
            start()
            return
        }
        let currentDisplays = backend.controllableDisplays()
        let timestamp = now()
        let sleptAt = asleepSince
        asleepSince = nil
        guard syncEnabled, store.lastBrightness != nil else {
            poll()
            return
        }

        // macOS fades the screens down right before sleep; restore the level from before that fade.
        if let sleptAt,
           let before = targetBefore(sleptAt.addingTimeInterval(-unplugRollbackWindow)),
           let current = store.lastBrightness,
           abs(before.value - current) > 0.001 {
            recordTargetBrightness(before.value, sourceName: before.sourceName, at: timestamp)
        }
        guard let target = store.lastBrightness else { return }

        // Hold the restored level through the post-wake window so a late dim from another app
        // (or macOS) is undone instead of being saved and synced to every display.
        preserveBrightnessUntil = max(preserveBrightnessUntil, timestamp.addingTimeInterval(wakeHoldWindow))
        let allIDs = Set(currentDisplays.map(\.id))
        for delay in wakeEnforceDelays {
            scheduleAfter(delay) { [weak self] in
                self?.enforcePreservedBrightness(for: allIDs)
            }
        }

        for display in currentDisplays where !display.isBuiltIn {
            pendingConnect[display.id] = PendingConnectState(
                deadline: timestamp.addingTimeInterval(connectMaxWait),
                settledHits: 0
            )
        }

        applyTargetToDisplays(currentDisplays, target: target, cooldown: writeCooldown, at: timestamp)
        scheduleReconnectVerification(for: currentDisplays.map(\.id))
        publishDisplays(from: currentDisplays, readings: Dictionary(uniqueKeysWithValues: currentDisplays.map { ($0.id, target) }))
    }

    public func setBrightnessManually(_ value: Float) {
        let clamped = clampBrightness(value)
        let timestamp = now()
        let currentDisplays = backend.controllableDisplays()

        preserveBrightnessUntil = .distantPast
        pendingConnect.removeAll()

        recordTargetBrightness(clamped, sourceName: "Monitor Control Sync", at: timestamp)
        applyTargetToDisplays(currentDisplays, target: clamped, cooldown: writeCooldown, at: timestamp)
        publishDisplays(from: currentDisplays, readings: Dictionary(uniqueKeysWithValues: currentDisplays.map { ($0.id, clamped) }))
    }

    public func syncAllToLastBrightness() {
        let currentDisplays = backend.controllableDisplays()
        let timestamp = now()
        let target = store.lastBrightness ?? targetBrightness
        applyTargetToDisplays(currentDisplays, target: target, cooldown: writeCooldown, at: timestamp)
        publishDisplays(from: currentDisplays, readings: Dictionary(uniqueKeysWithValues: currentDisplays.map { ($0.id, target) }))
    }

    // MARK: - Internal Helpers

    private func beginPreserveBrightnessOnUnplug(currentDisplays: [DisplayDescriptor], at timestamp: Date) {
        guard syncEnabled, store.lastBrightness != nil else { return }

        // macOS (auto-brightness, or another brightness app) can start dimming the laptop
        // before the unplug is visible to us, and that dim gets recorded as if the user set it.
        // Restore the brightness that was in effect just before the unplug instead.
        if let before = targetBefore(timestamp.addingTimeInterval(-unplugRollbackWindow)),
           let current = store.lastBrightness,
           abs(before.value - current) > 0.001 {
            recordTargetBrightness(before.value, sourceName: before.sourceName, at: timestamp)
        }
        guard let target = store.lastBrightness else { return }

        preserveBrightnessUntil = max(preserveBrightnessUntil, timestamp.addingTimeInterval(unplugPreserveWindow))

        let builtInOrRemaining = currentDisplays.filter { tracked[$0.id] != nil }
        for display in builtInOrRemaining {
            if let current = backend.readBrightness(for: display), abs(current - target) > 0.006 {
                _ = backend.writeBrightness(target, to: display)
            }
            var state = tracked[display.id] ?? TrackedDisplay(
                descriptor: display,
                lastKnownBrightness: target,
                suppressUntil: timestamp,
                lastReadAt: timestamp
            )
            state.lastKnownBrightness = target
            state.suppressUntil = max(state.suppressUntil, timestamp.addingTimeInterval(0.4))
            tracked[display.id] = state
        }

        let targetIDs = Set(builtInOrRemaining.map(\.id))
        for id in targetIDs {
            activeRamps.removeValue(forKey: id)
        }
        for delay in unplugEnforceDelays {
            scheduleAfter(delay) { [weak self] in
                self?.enforcePreservedBrightness(for: targetIDs)
            }
        }
    }

    /// True when the built-in display and an external display have both dropped below `target` by
    /// about the same amount, which is how a user's brightness keys (via MonitorControl) look.
    /// A late automatic dim from macOS/another app only moves the built-in display.
    private func isLockstepUserDim(
        currentDisplays: [DisplayDescriptor],
        target: Float,
        at timestamp: Date
    ) -> Bool {
        guard let builtIn = currentDisplays.first(where: \.isBuiltIn),
              let builtInValue = backend.readBrightness(for: builtIn) else { return false }
        let builtInDrop = target - builtInValue
        guard builtInDrop >= changeThreshold else { return false }

        for display in currentDisplays where !display.isBuiltIn {
            let value: Float?
            if display.transport == .ddc,
               let state = tracked[display.id],
               timestamp.timeIntervalSince(state.lastReadAt) < ddcPollInterval {
                value = state.lastKnownBrightness
            } else {
                value = backend.readBrightness(for: display)
            }
            guard let value else { continue }
            let externalDrop = target - value
            if externalDrop >= changeThreshold && abs(externalDrop - builtInDrop) <= spreadTolerance {
                return true
            }
        }
        return false
    }

    /// The most recent target brightness recorded at or before `cutoff`.
    private func targetBefore(_ cutoff: Date) -> TargetRecord? {
        targetHistory.last(where: { $0.timestamp <= cutoff })
    }

    private func enforcePreservedBrightness(for targetIDs: Set<CGDirectDisplayID>) {
        let timestamp = now()
        guard syncEnabled, timestamp < preserveBrightnessUntil, let target = store.lastBrightness else { return }
        let currentDisplays = backend.controllableDisplays()
        var updatedAny = false

        for display in currentDisplays where targetIDs.contains(display.id) {
            // Only undo dims; a higher reading is a user raise that poll() will adopt.
            if let current = backend.readBrightness(for: display), current >= target - 0.006 {
                continue
            }
            if backend.writeBrightness(target, to: display) {
                var state = tracked[display.id] ?? TrackedDisplay(
                    descriptor: display,
                    lastKnownBrightness: target,
                    suppressUntil: timestamp,
                    lastReadAt: timestamp
                )
                state.lastKnownBrightness = target
                state.suppressUntil = max(state.suppressUntil, timestamp.addingTimeInterval(0.35))
                tracked[display.id] = state
                updatedAny = true
            }
        }

        if updatedAny {
            publishDisplaysFromTracked(currentDisplays)
        }
    }

    private func handleNewDisplaysConnected(
        _ newlyConnected: [DisplayDescriptor],
        allDisplays: [DisplayDescriptor],
        at timestamp: Date
    ) {
        let target: Float
        if let saved = store.lastBrightness {
            target = saved
        } else if let existingBuiltIn = allDisplays.first(where: { $0.isBuiltIn && tracked[$0.id] != nil }),
                  let existingVal = backend.readBrightness(for: existingBuiltIn) {
            target = existingVal
            recordTargetBrightness(target, sourceName: existingBuiltIn.name, at: timestamp)
        } else if let firstNew = newlyConnected.first,
                  let newVal = backend.readBrightness(for: firstNew) {
            target = newVal
            recordTargetBrightness(target, sourceName: firstNew.name, at: timestamp)
        } else {
            target = targetBrightness
        }

        for display in newlyConnected {
            tracked[display.id] = TrackedDisplay(
                descriptor: display,
                lastKnownBrightness: target,
                suppressUntil: timestamp.addingTimeInterval(writeCooldown),
                lastReadAt: timestamp
            )
            pendingConnect[display.id] = PendingConnectState(
                deadline: timestamp.addingTimeInterval(connectMaxWait),
                settledHits: 0
            )
        }

        // Briefly protect existing displays from mode-change flicker without blocking user edits.
        for display in allDisplays where !newlyConnected.contains(where: { $0.id == display.id }) {
            if var existing = tracked[display.id] {
                let reconfigEnd = timestamp.addingTimeInterval(0.4)
                if existing.suppressUntil < reconfigEnd {
                    existing.suppressUntil = reconfigEnd
                }
                tracked[display.id] = existing
            }
        }

        guard syncEnabled else { return }

        applyTargetToDisplays(newlyConnected, target: target, cooldown: writeCooldown, at: timestamp)
        let existingNeedAlign = allDisplays.filter { display in
            guard !newlyConnected.contains(where: { $0.id == display.id }) else { return false }
            if let current = backend.readBrightness(for: display) {
                return abs(current - target) > 0.008
            }
            return true
        }
        if !existingNeedAlign.isEmpty {
            applyTargetToDisplays(existingNeedAlign, target: target, cooldown: writeCooldown, at: timestamp)
        }
        scheduleReconnectVerification(for: newlyConnected.map(\.id))
    }

    private func scheduleReconnectVerification(for displayIDs: [CGDirectDisplayID]) {
        let targetIDs = Set(displayIDs)
        for delay in [0.35, 0.9, 1.8, 3.0, 4.5] {
            scheduleAfter(delay) { [weak self] in
                self?.verifyConnectedDisplays(targetIDs)
            }
        }
    }

    private func verifyConnectedDisplays(_ targetIDs: Set<CGDirectDisplayID>) {
        guard syncEnabled, let target = store.lastBrightness else { return }
        let timestamp = now()
        let currentDisplays = backend.controllableDisplays()

        var updatedAny = false
        for display in currentDisplays where targetIDs.contains(display.id) {
            guard var pending = pendingConnect[display.id], timestamp < pending.deadline else {
                continue
            }

            if let current = backend.readBrightness(for: display), abs(current - target) <= settledTolerance {
                pending.settledHits += 1
                if pending.settledHits >= 2 {
                    pendingConnect.removeValue(forKey: display.id)
                } else {
                    pendingConnect[display.id] = pending
                }
                continue
            }

            pending.settledHits = 0
            pendingConnect[display.id] = pending

            if backend.writeBrightness(target, to: display) {
                var state = tracked[display.id] ?? TrackedDisplay(
                    descriptor: display,
                    lastKnownBrightness: target,
                    suppressUntil: timestamp,
                    lastReadAt: timestamp
                )
                state.lastKnownBrightness = target
                state.lastWrittenTarget = target
                state.settledAfterWrite = nil
                state.suppressUntil = max(state.suppressUntil, timestamp.addingTimeInterval(0.6))
                tracked[display.id] = state
                updatedAny = true
            }
        }

        if updatedAny {
            publishDisplaysFromTracked(currentDisplays)
        }
    }

    /// The display whose light sensor leads auto-brightness: the built-in display when present.
    private func autoBrightnessLeader(in displays: [DisplayDescriptor]) -> DisplayDescriptor? {
        displays.first(where: \.isBuiltIn) ?? displays.first
    }

    /// Both displays keep their own auto-brightness. The laptop leads: once its drift settles, the
    /// other displays are smoothly matched to it. A follower's own sensor drift is pulled back
    /// to the laptop's level once it settles, instead of being synced to the laptop.
    private func settleAutoDrift(
        currentDisplays: [DisplayDescriptor],
        readings: inout [CGDirectDisplayID: Float],
        at timestamp: Date
    ) {
        guard let leader = autoBrightnessLeader(in: currentDisplays), var leaderState = tracked[leader.id] else { return }

        if let started = leaderState.autoDriftStartedAt, let lastDrift = leaderState.lastDriftAt,
           timestamp.timeIntervalSince(lastDrift) >= autoSettleDelay
            || timestamp.timeIntervalSince(started) >= autoMaxWait {
            // Use the live reading so steps smaller than changeThreshold are matched too.
            let value = readings[leader.id] ?? leaderState.lastKnownBrightness
            leaderState.lastKnownBrightness = value
            // Keep collecting a still-moving drift from now; settle it again later.
            leaderState.autoDriftStartedAt = timestamp.timeIntervalSince(lastDrift) >= autoSettleDelay ? nil : timestamp
            if leaderState.autoDriftStartedAt == nil {
                leaderState.lastDriftAt = nil
            }
            tracked[leader.id] = leaderState
            recordTargetBrightness(value, sourceName: leader.name, at: timestamp)

            if syncEnabled {
                let followers = currentDisplays.filter { display in
                    guard display.id != leader.id else { return false }
                    let reading = readings[display.id] ?? tracked[display.id]?.lastKnownBrightness ?? -1
                    return abs(reading - value) > settledTolerance
                }
                applyTargetToDisplays(
                    followers,
                    target: value,
                    cooldown: writeCooldown,
                    at: timestamp,
                    rampDuration: autoDriftRampDuration
                )
                for follower in followers {
                    readings[follower.id] = value
                }
            }
        }

        guard leaderState.autoDriftStartedAt == nil else { return }
        let target = store.lastBrightness ?? targetBrightness
        for follower in currentDisplays where follower.id != leader.id {
            guard var state = tracked[follower.id],
                  let lastDrift = state.lastDriftAt,
                  timestamp.timeIntervalSince(lastDrift) >= autoSettleDelay else { continue }
            state.autoDriftStartedAt = nil
            state.lastDriftAt = nil
            tracked[follower.id] = state
            if syncEnabled && abs(state.lastKnownBrightness - target) >= spreadTolerance {
                applyTargetToDisplays(
                    [follower],
                    target: target,
                    cooldown: writeCooldown,
                    at: timestamp,
                    rampDuration: autoDriftRampDuration
                )
                readings[follower.id] = target
            }
        }
    }

    private func reconcileDriftIfNeeded(
        currentDisplays: [DisplayDescriptor],
        readings: inout [CGDirectDisplayID: Float],
        at timestamp: Date
    ) {
        guard timestamp.timeIntervalSince(lastReconcileAt) >= reconcileCooldown else { return }

        let anySuppressed = currentDisplays.contains { display in
            guard let state = tracked[display.id] else { return false }
            return timestamp < state.suppressUntil
        }
        guard !anySuppressed else { return }
        // Never fight auto-brightness that is still moving; settleAutoDrift handles it once it stops.
        let anyDrifting = currentDisplays.contains { tracked[$0.id]?.autoDriftStartedAt != nil }
        guard !anyDrifting else { return }
        let leaderID = autoBrightnessLeader(in: currentDisplays)?.id

        let values = currentDisplays.compactMap { readings[$0.id] }
        guard let minVal = values.min(), let maxVal = values.max() else { return }
        let target = store.lastBrightness ?? targetBrightness
        let maxDeviation = values.map { abs($0 - target) }.max() ?? 0

        guard (maxVal - minVal) >= spreadTolerance || maxDeviation >= spreadTolerance else { return }

        let drifted = currentDisplays.filter { display in
            guard display.id != leaderID, let val = readings[display.id] else { return false }
            guard abs(val - target) >= spreadTolerance else { return false }
            // Avoid rewriting a display that already settled at its hardware-quantized step for this same target.
            if let state = tracked[display.id],
               let written = state.lastWrittenTarget,
               let settled = state.settledAfterWrite,
               abs(written - target) < 0.002,
               abs(val - settled) < 0.004,
               abs(settled - target) <= quantizationTolerance {
                return false
            }
            return true
        }
        guard !drifted.isEmpty else { return }

        lastReconcileAt = timestamp
        applyTargetToDisplays(
            drifted,
            target: target,
            cooldown: writeCooldown,
            at: timestamp,
            rampDuration: autoDriftRampDuration
        )
        for display in drifted {
            readings[display.id] = target
        }
    }

    private func applyTargetToDisplays(
        _ targets: [DisplayDescriptor],
        target: Float,
        cooldown: TimeInterval,
        at timestamp: Date,
        rampDuration: TimeInterval? = nil
    ) {
        let clamped = clampBrightness(target)
        for display in targets {
            let canRamp = smoothTransitions
                && display.transport == .displayServices
                && (rampDuration ?? 0) > 0

            if canRamp, let duration = rampDuration {
                let startValue: Float
                if activeRamps[display.id] != nil, let inFlight = tracked[display.id]?.lastKnownBrightness {
                    startValue = inFlight
                } else {
                    startValue = tracked[display.id]?.lastKnownBrightness ?? backend.readBrightness(for: display) ?? clamped
                }

                if abs(clamped - startValue) >= minimumRampDelta {
                    startRamp(
                        for: display,
                        from: startValue,
                        to: clamped,
                        duration: duration,
                        cooldown: cooldown,
                        at: timestamp
                    )
                    continue
                }
            }

            activeRamps.removeValue(forKey: display.id)
            _ = backend.writeBrightness(clamped, to: display)
            var state = tracked[display.id] ?? TrackedDisplay(
                descriptor: display,
                lastKnownBrightness: clamped,
                suppressUntil: timestamp,
                lastReadAt: timestamp
            )
            state.descriptor = display
            state.lastKnownBrightness = clamped
            state.lastWrittenTarget = clamped
            state.settledAfterWrite = nil
            state.autoDriftStartedAt = nil
            state.lastDriftAt = nil
            state.suppressUntil = max(state.suppressUntil, timestamp.addingTimeInterval(cooldown))
            tracked[display.id] = state
        }
    }

    private func startRamp(
        for display: DisplayDescriptor,
        from startValue: Float,
        to targetValue: Float,
        duration: TimeInterval,
        cooldown: TimeInterval,
        at timestamp: Date
    ) {
        rampGeneration += 1
        let generation = rampGeneration
        let ramp = ActiveRamp(
            display: display,
            startValue: startValue,
            targetValue: targetValue,
            startedAt: timestamp,
            duration: duration,
            generation: generation
        )
        activeRamps[display.id] = ramp

        // Start moving immediately with the first smoothed frame so sync feels instant.
        let initialProgress = min(max(rampStepInterval / duration, 0), 1)
        let initialValue = easedBrightness(from: startValue, to: targetValue, progress: initialProgress)
        _ = backend.writeBrightness(initialValue, to: display, smooth: false)

        var state = tracked[display.id] ?? TrackedDisplay(
            descriptor: display,
            lastKnownBrightness: initialValue,
            suppressUntil: timestamp,
            lastReadAt: timestamp
        )
        state.descriptor = display
        state.lastKnownBrightness = initialValue
        state.lastWrittenTarget = initialProgress >= 1 ? targetValue : nil
        state.settledAfterWrite = nil
        state.autoDriftStartedAt = nil
        state.lastDriftAt = nil
        state.suppressUntil = max(state.suppressUntil, timestamp.addingTimeInterval(cooldown))
        tracked[display.id] = state

        if initialProgress >= 1 {
            activeRamps.removeValue(forKey: display.id)
            return
        }

        scheduleAfter(rampStepInterval) { [weak self] in
            self?.stepRamp(displayID: display.id, generation: generation, cooldown: cooldown)
        }
    }

    private func stepRamp(displayID: CGDirectDisplayID, generation: Int, cooldown: TimeInterval) {
        guard let ramp = activeRamps[displayID], ramp.generation == generation else { return }
        let timestamp = now()
        guard syncEnabled, asleepSince == nil, timestamp >= preserveBrightnessUntil, var state = tracked[displayID] else {
            activeRamps.removeValue(forKey: displayID)
            return
        }

        let elapsed = timestamp.timeIntervalSince(ramp.startedAt)
        let progress = min(max(elapsed / ramp.duration, 0), 1)
        let value = progress >= 1
            ? ramp.targetValue
            : easedBrightness(from: ramp.startValue, to: ramp.targetValue, progress: progress)

        _ = backend.writeBrightness(value, to: ramp.display, smooth: false)
        state.descriptor = ramp.display
        state.lastKnownBrightness = value
        state.suppressUntil = max(state.suppressUntil, timestamp.addingTimeInterval(cooldown))

        if progress >= 1 || abs(value - ramp.targetValue) < 0.0005 {
            state.lastKnownBrightness = ramp.targetValue
            state.lastWrittenTarget = ramp.targetValue
            state.settledAfterWrite = nil
            tracked[displayID] = state
            activeRamps.removeValue(forKey: displayID)
            return
        }

        tracked[displayID] = state
        scheduleAfter(rampStepInterval) { [weak self] in
            self?.stepRamp(displayID: displayID, generation: generation, cooldown: cooldown)
        }
    }

    private func easedBrightness(from start: Float, to target: Float, progress: Double) -> Float {
        // Normalized exponential smoothing (tau = duration / 4.6 so ~99% settles by progress = 1.0).
        // Avoids the initial jump-and-brake pulse of cubic ease-out when holding brightness keys.
        let clamped = min(max(progress, 0.0), 1.0)
        if clamped >= 1.0 { return clampBrightness(target) }
        let k = 4.6
        let raw = 1.0 - exp(-k * clamped)
        let norm = 1.0 - exp(-k)
        let eased = Float(raw / norm)
        return clampBrightness(start + (target - start) * eased)
    }

    private func recordTargetBrightness(_ value: Float, sourceName: String?, at timestamp: Date) {
        let clamped = clampBrightness(value)
        store.lastBrightness = clamped
        store.lastSourceName = sourceName
        store.lastUpdatedAt = timestamp

        targetHistory.append(TargetRecord(timestamp: timestamp, value: clamped, sourceName: sourceName))
        // Keep recent entries plus the newest one older than the retention window as a baseline.
        let retentionCutoff = timestamp.addingTimeInterval(-targetHistoryRetention)
        if let baselineIndex = targetHistory.lastIndex(where: { $0.timestamp < retentionCutoff }), baselineIndex > 0 {
            targetHistory.removeFirst(baselineIndex)
        }

        targetBrightness = clamped
        lastSourceName = sourceName
        lastUpdatedAt = timestamp
    }

    private func publishDisplays(from currentDisplays: [DisplayDescriptor], readings: [CGDirectDisplayID: Float]) {
        let next = currentDisplays.map { display in
            let level = readings[display.id] ?? tracked[display.id]?.lastKnownBrightness ?? targetBrightness
            return DisplayStatus(descriptor: display, brightness: clampBrightness(level))
        }
        if next != displays {
            displays = next
        }
    }

    private func publishDisplaysFromTracked(_ currentDisplays: [DisplayDescriptor]) {
        let next = currentDisplays.map { display in
            let level = tracked[display.id]?.lastKnownBrightness ?? targetBrightness
            return DisplayStatus(descriptor: display, brightness: clampBrightness(level))
        }
        if next != displays {
            displays = next
        }
    }
}
