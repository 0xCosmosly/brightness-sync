import CoreGraphics
import Foundation
import ObjectiveC

/// Makes True Tone on a newly connected monitor warm up once instead of warm -> cool -> warm.
///
/// Apple displays such as the Studio Display connect in two stages. macOS first sets up the picture
/// and starts True Tone using the laptop's light sensor; ~2-3s later the monitor's USB side (camera,
/// speakers, its own light sensor) comes up and macOS rebuilds the display's color setup from scratch,
/// resetting it to neutral white before True Tone warms it again.
///
/// The moment a monitor connects, this pauses True Tone on that monitor only, using CoreBrightness's
/// per-display "preset" override (the same mechanism reference color modes use; the user's True Tone
/// setting is never changed). macOS's stage-2 rebuild discards the override by itself, so True Tone
/// then warms the monitor exactly once. If no rebuild happens, the override is released after a timeout.
final class TrueToneSmoother {
    private static let overrideKey = "CBDisplayPresetDisableHarmony" as NSString
    private static let trueToneEnabledKey = "ColorAdaptationEnabled" as NSString
    private static let releaseTimeout: TimeInterval = 10.0
    private static let pollInterval: TimeInterval = 0.2

    private typealias SetFn = @convention(c) (AnyObject, Selector, AnyObject, NSString, UInt64) -> Bool
    private typealias CopyFn = @convention(c) (AnyObject, Selector, NSString, UInt64) -> Unmanaged<AnyObject>?

    private let client: NSObject?
    private let setFn: SetFn?
    private let copyFn: CopyFn?
    private let setSel = NSSelectorFromString("setProperty:withKey:andDisplay:")
    private let copySel = NSSelectorFromString("copyPropertyForKey:andDisplay:")
    private var active: Set<CGDirectDisplayID> = []

    init() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let cls = NSClassFromString("BrightnessSystemClient") as? NSObject.Type,
              cls.instancesRespond(to: setSel), cls.instancesRespond(to: copySel),
              let setImp = class_getMethodImplementation(cls, setSel),
              let copyImp = class_getMethodImplementation(cls, copySel) else {
            client = nil
            setFn = nil
            copyFn = nil
            return
        }
        client = cls.init()
        setFn = unsafeBitCast(setImp, to: SetFn.self)
        copyFn = unsafeBitCast(copyImp, to: CopyFn.self)
    }

    /// Call as soon as a display is added (no debounce: the first True Tone ramp starts immediately).
    func displayAdded(_ displayID: CGDirectDisplayID) {
        let enabled = UserDefaults.standard.object(forKey: "MonitorControlSync.smoothTrueToneOnConnect") as? Bool ?? true
        guard enabled, client != nil, CGDisplayIsBuiltin(displayID) == 0, !active.contains(displayID) else { return }
        active.insert(displayID)
        hold(displayID, startedAt: Date(), confirmed: false)
    }

    private func hold(_ displayID: CGDirectDisplayID, startedAt: Date, confirmed: Bool) {
        guard active.contains(displayID) else { return }
        let elapsed = Date().timeIntervalSince(startedAt)
        let current = readNumber(Self.overrideKey, displayID)

        if !confirmed {
            // The display's color module may not exist for the first few hundred ms; keep trying briefly.
            if current == 1 {
                schedule(displayID, startedAt, confirmed: true)
                return
            }
            guard elapsed < 2.0 else { return finish(displayID) }
            // Only act when True Tone is on for this display (unknown counts as on while it initializes).
            if readNumber(Self.trueToneEnabledKey, displayID) != 0 {
                write(1, displayID)
            }
            schedule(displayID, startedAt, confirmed: false)
            return
        }

        // Confirmed paused. macOS's stage-2 rebuild resets the override to 0 on its own: we're done.
        if current == 0 || current == nil {
            return finish(displayID)
        }
        if elapsed >= Self.releaseTimeout {
            write(0, displayID)
            return finish(displayID)
        }
        schedule(displayID, startedAt, confirmed: true)
    }

    private func schedule(_ displayID: CGDirectDisplayID, _ startedAt: Date, confirmed: Bool) {
        let delay = confirmed ? Self.pollInterval : 0.05
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.hold(displayID, startedAt: startedAt, confirmed: confirmed)
        }
    }

    private func finish(_ displayID: CGDirectDisplayID) {
        active.remove(displayID)
    }

    /// Release any override still held (e.g. on quit) so True Tone is never left paused.
    func releaseAll() {
        for displayID in active where readNumber(Self.overrideKey, displayID) == 1 {
            write(0, displayID)
        }
        active.removeAll()
    }

    private func readNumber(_ key: NSString, _ displayID: CGDirectDisplayID) -> Int? {
        guard let client, let copyFn,
              let value = copyFn(client, copySel, key, UInt64(displayID))?.takeRetainedValue() as? NSNumber else { return nil }
        return value.intValue
    }

    private func write(_ value: Int, _ displayID: CGDirectDisplayID) {
        guard let client, let setFn else { return }
        _ = setFn(client, setSel, NSNumber(value: value), Self.overrideKey, UInt64(displayID))
    }
}
