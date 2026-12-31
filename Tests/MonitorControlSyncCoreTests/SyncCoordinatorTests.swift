import CoreGraphics
import Foundation
import Testing
@testable import MonitorControlSyncCore

private final class MockBrightnessStore: BrightnessStore {
    var lastBrightness: Float?
    var lastSourceName: String?
    var lastUpdatedAt: Date?
    var syncEnabled: Bool = true
}

private final class MockBrightnessBackend: BrightnessBackend {
    var displays: [DisplayDescriptor] = []
    var brightnessValues: [CGDirectDisplayID: Float] = [:]
    var writeFailures: Set<CGDirectDisplayID> = []
    var writeHistory: [(CGDirectDisplayID, Float)] = []
    var quantizeStep: Float?

    func controllableDisplays() -> [DisplayDescriptor] {
        displays
    }

    func readBrightness(for display: DisplayDescriptor) -> Float? {
        brightnessValues[display.id]
    }

    func writeBrightness(_ brightness: Float, to display: DisplayDescriptor) -> Bool {
        writeHistory.append((display.id, brightness))
        if writeFailures.contains(display.id) {
            return false
        }
        var applied = clampBrightness(brightness)
        if let step = quantizeStep, step > 0 {
            applied = clampBrightness((applied / step).rounded() * step)
        }
        brightnessValues[display.id] = applied
        return true
    }
}

private final class TestClock {
    var current: Date
    var scheduledBlocks: [(fireAt: Date, block: () -> Void)] = []

    init(start: Date = Date(timeIntervalSince1970: 1_000_000)) {
        self.current = start
    }

    func advance(by seconds: TimeInterval) {
        let target = current.addingTimeInterval(seconds)
        while true {
            guard let nextIndex = scheduledBlocks.indices.min(by: { scheduledBlocks[$0].fireAt < scheduledBlocks[$1].fireAt }),
                  scheduledBlocks[nextIndex].fireAt <= target else {
                break
            }
            let item = scheduledBlocks.remove(at: nextIndex)
            current = item.fireAt
            item.block()
        }
        current = target
    }

    func schedule(after delay: TimeInterval, block: @escaping () -> Void) {
        scheduledBlocks.append((current.addingTimeInterval(delay), block))
    }
}

@Suite("SyncCoordinator")
struct SyncCoordinatorTests {
    private let builtIn = DisplayDescriptor(
        id: 1,
        name: "MacBook Pro",
        isBuiltIn: true,
        transport: .displayServices,
        persistentKey: "builtin"
    )
    private let studio = DisplayDescriptor(
        id: 4,
        name: "Studio Display",
        isBuiltIn: false,
        transport: .displayServices,
        persistentKey: "ext-1552-44602-123"
    )

    @Test("First launch seeds from built-in display and aligns external display")
    func firstLaunchAlignsExternalToBuiltIn() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.72, 4: 0.30]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        #expect(abs((store.lastBrightness ?? 0) - 0.72) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.72) < 0.001)
    }

    @Test("Changing either display syncs the other display")
    func bidirectionalSyncWhenBothConnected() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.50, 4: 0.50]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            smoothTransitions: false,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.brightnessValues[1] = 0.82
        coordinator.poll()

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.82) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.82) < 0.001)
        #expect(store.lastSourceName == "MacBook Pro")

        clock.advance(by: 1.0)
        backend.brightnessValues[4] = 0.36
        coordinator.poll()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.36) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.36) < 0.001)
        #expect(store.lastSourceName == "Studio Display")
    }

    @Test("Reconnecting external display uses last brightness set on laptop")
    func reconnectUsesLastLaptopBrightnessDespiteStaleMonitorValue() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.60, 4: 0.60]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.displays = [builtIn]
        backend.brightnessValues.removeValue(forKey: 4)
        coordinator.handleTopologyChange()

        clock.advance(by: 1.0)
        backend.brightnessValues[1] = 0.91
        coordinator.poll()
        #expect(abs((store.lastBrightness ?? 0) - 0.91) < 0.001)

        clock.advance(by: 1.0)
        backend.displays = [builtIn, studio]
        backend.brightnessValues[4] = 0.25
        coordinator.handleTopologyChange()

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.91) < 0.001)
        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.91) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.91) < 0.001)
    }

    @Test("Opening MacBook lid after changing external display syncs laptop to external")
    func clamshellOpenSyncsBuiltInToExternalLastBrightness() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.50, 4: 0.50]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.displays = [studio]
        backend.brightnessValues.removeValue(forKey: 1)
        coordinator.handleTopologyChange()

        clock.advance(by: 1.0)
        backend.brightnessValues[4] = 0.22
        coordinator.poll()

        clock.advance(by: 1.0)
        backend.displays = [builtIn, studio]
        backend.brightnessValues[1] = 0.80
        coordinator.handleTopologyChange()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.22) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.22) < 0.001)
    }

    @Test("Delayed display readiness is caught by reconnect verification retries")
    func delayedDisplayInitializationIsCorrectedOnRetry() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn]
        backend.brightnessValues = [1: 0.78]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.displays = [builtIn, studio]
        backend.brightnessValues[4] = 0.40
        backend.writeFailures = [4]
        coordinator.handleTopologyChange()
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.40) < 0.001)

        backend.writeFailures.remove(4)
        clock.advance(by: 0.40)

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.78) < 0.001)
    }

    @Test("Hardware quantization does not cause feedback loop")
    func hardwareQuantizationDoesNotLoop() {
        let backend = MockBrightnessBackend()
        backend.quantizeStep = 0.015625
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.50, 4: 0.50]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            smoothTransitions: false,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.writeHistory.removeAll()

        backend.brightnessValues[1] = 0.70
        coordinator.poll()
        let writesAfterChange = backend.writeHistory.count
        #expect(writesAfterChange == 1)

        clock.advance(by: 0.3)
        coordinator.poll()
        clock.advance(by: 1.0)
        coordinator.poll()

        #expect(backend.writeHistory.count == writesAfterChange)
    }

    @Test("Pausing and resuming sync respects syncEnabled")
    func pauseAndResumeSync() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.50, 4: 0.50]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        coordinator.syncEnabled = false
        backend.brightnessValues[1] = 0.90
        coordinator.poll()

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.50) < 0.001)

        clock.advance(by: 1.0)
        coordinator.syncEnabled = true
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.90) < 0.001)
    }

    @Test("Wake reapplies last brightness across all displays")
    func wakeReappliesLastBrightness() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.64, 4: 0.64]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 5.0)
        backend.brightnessValues[4] = 0.35
        coordinator.handleWake()

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.64) < 0.001)
        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.64) < 0.001)
    }

    @Test("Unplugging external display prevents macOS from dimming MacBook")
    func unplugPreservesLaptopBrightness() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.75, 4: 0.75]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.displays = [builtIn]
        backend.brightnessValues.removeValue(forKey: 4)
        backend.brightnessValues[1] = 0.45
        coordinator.handleTopologyChange()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.75) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.75) < 0.001)

        clock.advance(by: 0.35)
        backend.brightnessValues[1] = 0.50
        clock.advance(by: 0.45)

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.75) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.75) < 0.001)
    }

    @Test("Power source unplug preserves laptop brightness")
    func powerSourceChangePreservesBrightness() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn]
        backend.brightnessValues = [1: 0.80]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 2.0)
        backend.brightnessValues[1] = 0.55
        coordinator.handlePowerSourceChange()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.80) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.80) < 0.001)
    }

    @Test("Dim recorded just before unplug is rolled back to pre-unplug brightness")
    func dimBeforeUnplugDetectionIsRolledBack() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.875, 4: 0.875]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 5.0)
        coordinator.poll()

        // macOS starts dimming the laptop a moment before the display disappears from the list.
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.4375
        coordinator.poll()
        #expect(abs((store.lastBrightness ?? 0) - 0.4375) < 0.001)

        clock.advance(by: 0.3)
        backend.displays = [builtIn]
        backend.brightnessValues.removeValue(forKey: 4)
        coordinator.handleTopologyChange()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.875) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.875) < 0.001)

        // A late dim a few seconds after unplug is still reverted.
        clock.advance(by: 3.0)
        backend.brightnessValues[1] = 0.5625
        coordinator.poll()
        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.875) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.875) < 0.001)

        // After the hold window, a user change is adopted normally.
        clock.advance(by: 3.0)
        coordinator.poll()
        backend.brightnessValues[1] = 0.70
        coordinator.poll()
        #expect(abs((store.lastBrightness ?? 0) - 0.70) < 0.001)
    }

    @Test("Another app dimming after wake is undone and not synced")
    func dimAfterWakeIsUndone() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.4334, 4: 0.4334]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 5.0)
        coordinator.poll()

        coordinator.handleSleep()
        clock.advance(by: 60.0)
        coordinator.handleWake()

        // ~3s after wake another app pushes the laptop down step by step toward 0.
        for value: Float in [0.28, 0.15, 0.003, 0.0] {
            clock.advance(by: 0.3)
            backend.brightnessValues[1] = value
            coordinator.poll()
        }
        clock.advance(by: 3.0)
        coordinator.poll()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.4334) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.4334) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.4334) < 0.001)
    }

    @Test("Dimming both displays right after wake is adopted instead of held")
    func userDimAfterWakeIsNotResisted() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 1.0, 4: 1.0]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 5.0)
        coordinator.poll()

        coordinator.handleSleep()
        clock.advance(by: 60.0)
        coordinator.handleWake()

        // User presses brightness down ~3.8s after wake; MonitorControl ramps both displays together.
        clock.advance(by: 3.8)
        backend.brightnessValues[1] = 0.9375
        backend.brightnessValues[4] = 0.9375
        coordinator.poll()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.9375) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.9375) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.9375) < 0.001)

        // The rest of the key ramp is followed down too, not snapped back to the old target.
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.875
        backend.brightnessValues[4] = 0.875
        coordinator.poll()
        clock.advance(by: 2.0)
        coordinator.poll()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.875) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.875) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.875) < 0.001)
    }

    @Test("Fade right before sleep is rolled back on wake")
    func fadeBeforeSleepIsRolledBack() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.60, 4: 0.60]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 5.0)
        coordinator.poll()

        // macOS fades the laptop before display sleep; the fade gets synced and saved.
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.20
        coordinator.poll()
        #expect(abs((store.lastBrightness ?? 0) - 0.20) < 0.001)

        clock.advance(by: 0.5)
        coordinator.handleSleep()
        backend.brightnessValues = [1: 0.20, 4: 0.20]
        clock.advance(by: 600.0)
        coordinator.handleWake()

        #expect(abs((store.lastBrightness ?? 0) - 0.60) < 0.001)
        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.60) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.60) < 0.001)
    }

    @Test("Near-zero reading is never saved or synced")
    func nearZeroReadingIsIgnored() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.50, 4: 0.50]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 5.0)
        coordinator.poll()

        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.0
        coordinator.poll()

        #expect(abs((store.lastBrightness ?? 0) - 0.50) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.50) < 0.001)

        // Coming back from the fade is not a change either.
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.50
        coordinator.poll()
        #expect(abs((store.lastBrightness ?? 0) - 0.50) < 0.001)
    }

    @Test("Slow external monitor initialization up to 3.5s still syncs")
    func slowMonitorInitializationStillSyncs() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn]
        backend.brightnessValues = [1: 0.88]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 1.0)
        backend.displays = [builtIn, studio]
        backend.brightnessValues[4] = 0.30
        backend.writeFailures = [4]
        coordinator.handleTopologyChange()

        clock.advance(by: 2.5)
        backend.writeFailures.remove(4)
        clock.advance(by: 0.6)

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.88) < 0.001)
    }

    @Test("Gradual drift between displays is reconciled")
    func gradualDriftIsReconciled() {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.75, 4: 0.75]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            smoothTransitions: false,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 2.0)
        backend.brightnessValues[1] = 0.740
        backend.brightnessValues[4] = 0.756
        coordinator.poll()

        // Auto drift settles, then the laptop's level wins.
        clock.advance(by: 2.0)
        coordinator.poll()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.740) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.740) < 0.001)
    }

    private func makeSyncedPair(_ level: Float, smoothTransitions: Bool = false) -> (MockBrightnessBackend, MockBrightnessStore, TestClock, SyncCoordinator) {
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: level, 4: level]
        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            smoothTransitions: smoothTransitions,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 5.0)
        coordinator.poll()
        backend.writeHistory.removeAll()
        return (backend, store, clock, coordinator)
    }

    @Test("Laptop auto-brightness drift syncs once after it settles, not every step")
    func laptopAutoDriftSyncsOnceSettled() {
        let (backend, store, clock, coordinator) = makeSyncedPair(0.5446)

        // Auto-brightness ramps the laptop up in small steps.
        for value: Float in [0.5506, 0.5566, 0.5626, 0.5686, 0.5746, 0.5806, 0.5866, 0.5926] {
            clock.advance(by: 0.6)
            backend.brightnessValues[1] = value
            coordinator.poll()
        }
        #expect(backend.writeHistory.isEmpty)

        // Final step is smaller than the change threshold but still matched once settled.
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.5968
        coordinator.poll()
        clock.advance(by: 1.5)
        coordinator.poll()

        #expect(backend.writeHistory.count == 1)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.5968) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.5968) < 0.001)
    }

    @Test("Long continuous laptop drift still syncs every few seconds")
    func longLaptopDriftSyncsPeriodically() {
        let (backend, _, clock, coordinator) = makeSyncedPair(0.40)
        var value: Float = 0.40
        for _ in 0..<20 {
            clock.advance(by: 0.3)
            value += 0.006
            backend.brightnessValues[1] = value
            coordinator.poll()
        }
        #expect(!backend.writeHistory.filter { $0.0 == 4 }.isEmpty)
    }

    @Test("Monitor's own auto-brightness drift is pulled back to the laptop")
    func monitorAutoDriftFollowsLaptop() {
        let (backend, store, clock, coordinator) = makeSyncedPair(0.50)

        for value: Float in [0.508, 0.516, 0.524, 0.532] {
            clock.advance(by: 0.6)
            backend.brightnessValues[4] = value
            coordinator.poll()
        }
        #expect(backend.writeHistory.isEmpty)

        clock.advance(by: 2.0)
        coordinator.poll()

        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.50) < 0.001)
        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.50) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.50) < 0.001)
    }

    @Test("Brightness key on the monitor syncs instantly, including the tail of its ramp")
    func monitorKeyPressSyncsInstantly() {
        let (backend, store, clock, coordinator) = makeSyncedPair(0.50)

        clock.advance(by: 0.3)
        backend.brightnessValues[4] = 0.55
        coordinator.poll()
        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.55) < 0.001)

        // Remainder of the smooth key ramp is a small step but still the user's change.
        clock.advance(by: 0.3)
        backend.brightnessValues[4] = 0.5625
        coordinator.poll()
        clock.advance(by: 3.0)
        coordinator.poll()

        #expect(abs((backend.brightnessValues[1] ?? 0) - 0.5625) < 0.001)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.5625) < 0.001)
        #expect(abs((store.lastBrightness ?? 0) - 0.5625) < 0.001)
    }

    @Test("Quantized hardware step does not cause reconcile flicker loop")
    func quantizedStepDoesNotFlickerLoop() {
        let backend = MockBrightnessBackend()
        backend.quantizeStep = 0.032 // coarser than spreadTolerance (0.015)
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, studio]
        backend.brightnessValues = [1: 0.64, 4: 0.64]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            smoothTransitions: false,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()

        clock.advance(by: 2.0)
        backend.writeHistory.removeAll()

        // Built-in set to 0.70; studio quantizes to 0.704 or 0.672 (~0.016 away).
        backend.brightnessValues[1] = 0.70
        coordinator.poll()
        let writesAfterSync = backend.writeHistory.count
        #expect(writesAfterSync == 1)

        // Advance inside cooldown so studio's quantized value is recorded as settledAfterWrite.
        clock.advance(by: 0.4)
        coordinator.poll()

        // Advance well past writeCooldown and reconcileCooldown; no repeated rewrites should occur.
        clock.advance(by: 4.0)
        coordinator.poll()
        clock.advance(by: 4.0)
        coordinator.poll()

        #expect(backend.writeHistory.count == writesAfterSync)
    }

    @Test("User change smoothly ramps DisplayServices follower to target")
    func userChangeSmoothlyRampsFollower() {
        let (backend, store, clock, coordinator) = makeSyncedPair(0.30, smoothTransitions: true)

        clock.advance(by: 0.1)
        backend.brightnessValues[1] = 0.80
        coordinator.poll()

        // First smoothed step moves immediately toward target without jumping all the way.
        let firstValue = backend.brightnessValues[4] ?? 0
        #expect(firstValue > 0.30)
        #expect(firstValue < 0.80)
        #expect(coordinator.isUserAdjustmentActive == true)
        #expect(abs((store.lastBrightness ?? 0) - 0.80) < 0.001)

        clock.advance(by: 0.30)

        let studioWrites = backend.writeHistory.filter { $0.0 == 4 }.map(\.1)
        #expect(studioWrites.count >= 5)
        // Monotonically increasing exponential smoothing curve.
        for pair in zip(studioWrites, studioWrites.dropFirst()) {
            #expect(pair.1 >= pair.0 - 0.0001)
        }
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.80) < 0.001)

        clock.advance(by: 1.0)
        coordinator.poll()
        #expect(coordinator.isUserAdjustmentActive == false)
    }

    @Test("Mid-ramp target change continues smoothly from in-flight level")
    func midRampRetargetContinuesFromCurrentLevel() {
        let (backend, _, clock, coordinator) = makeSyncedPair(0.20, smoothTransitions: true)

        clock.advance(by: 0.1)
        backend.brightnessValues[1] = 0.80
        coordinator.poll()

        clock.advance(by: 0.05)
        let midValue = backend.brightnessValues[4] ?? 0
        #expect(midValue > 0.20 && midValue < 0.80)

        // Retarget downward before the first ramp finishes.
        backend.writeHistory.removeAll()
        backend.brightnessValues[1] = 0.40
        coordinator.poll()

        let firstRetargetWrite = backend.writeHistory.first(where: { $0.0 == 4 })?.1 ?? 0
        // Should move from midValue toward 0.40, never snapping back to 0.20.
        #expect(firstRetargetWrite > 0.35)
        #expect(firstRetargetWrite <= max(midValue, 0.40) + 0.05)

        clock.advance(by: 0.25)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.40) < 0.001)
    }

    @Test("Auto-brightness drift smoothly ramps follower once settled")
    func autoDriftSmoothlyRampsFollower() {
        let (backend, _, clock, coordinator) = makeSyncedPair(0.40, smoothTransitions: true)

        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.42
        coordinator.poll()
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.44
        coordinator.poll()
        clock.advance(by: 0.3)
        backend.brightnessValues[1] = 0.46
        coordinator.poll()
        #expect(backend.writeHistory.isEmpty)

        // Drift settles and begins gentle ramp.
        clock.advance(by: 1.5)
        coordinator.poll()
        let initialRamp = backend.brightnessValues[4] ?? 0
        #expect(initialRamp > 0.40 && initialRamp < 0.46)

        clock.advance(by: 0.8)
        let writes = backend.writeHistory.filter { $0.0 == 4 }
        #expect(writes.count >= 10)
        #expect(abs((backend.brightnessValues[4] ?? 0) - 0.46) < 0.001)
    }

    @Test("DDC external display writes once without ramping")
    func ddcDisplayWritesDirectlyWithoutRamping() {
        let ddcMonitor = DisplayDescriptor(
            id: 9,
            name: "Dell U2723QE",
            isBuiltIn: false,
            transport: .ddc,
            persistentKey: "ext-4268-1234-5678"
        )
        let backend = MockBrightnessBackend()
        let store = MockBrightnessStore()
        let clock = TestClock()
        backend.displays = [builtIn, ddcMonitor]
        backend.brightnessValues = [1: 0.50, 9: 0.50]

        let coordinator = SyncCoordinator(
            backend: backend,
            store: store,
            now: { clock.current },
            scheduleAfter: clock.schedule
        )
        coordinator.start()
        clock.advance(by: 4.0)
        backend.writeHistory.removeAll()

        backend.brightnessValues[1] = 0.85
        coordinator.poll()
        clock.advance(by: 0.5)

        let ddcWrites = backend.writeHistory.filter { $0.0 == 9 }
        #expect(ddcWrites.count == 1)
        #expect(abs((backend.brightnessValues[9] ?? 0) - 0.85) < 0.001)
    }
}
