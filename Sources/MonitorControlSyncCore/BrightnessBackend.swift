import AppKit
import CoreGraphics
import Foundation
import IOKit
import ObjectiveC

public protocol BrightnessBackend: AnyObject {
    func controllableDisplays() -> [DisplayDescriptor]
    func readBrightness(for display: DisplayDescriptor) -> Float?
    @discardableResult
    func writeBrightness(_ brightness: Float, to display: DisplayDescriptor) -> Bool
    @discardableResult
    func writeBrightness(_ brightness: Float, to display: DisplayDescriptor, smooth: Bool) -> Bool
}

public extension BrightnessBackend {
    @discardableResult
    func writeBrightness(_ brightness: Float, to display: DisplayDescriptor, smooth: Bool) -> Bool {
        writeBrightness(brightness, to: display)
    }
}

// MARK: - DisplayServices Private Framework Bridge

final class DisplayServicesBridge {
    typealias CanChangeFn = @convention(c) (CGDirectDisplayID) -> Bool
    typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let handle: UnsafeMutableRawPointer?
    private let canChangeFn: CanChangeFn?
    private let getBrightnessFn: GetBrightnessFn?
    private let setBrightnessFn: SetBrightnessFn?
    private let setBrightnessSmoothFn: SetBrightnessFn?

    init() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        let h = dlopen(path, RTLD_LAZY)
        self.handle = h
        if let h {
            self.canChangeFn = dlsym(h, "DisplayServicesCanChangeBrightness")
                .map { unsafeBitCast($0, to: CanChangeFn.self) }
            self.getBrightnessFn = dlsym(h, "DisplayServicesGetBrightness")
                .map { unsafeBitCast($0, to: GetBrightnessFn.self) }
            self.setBrightnessFn = dlsym(h, "DisplayServicesSetBrightness")
                .map { unsafeBitCast($0, to: SetBrightnessFn.self) }
            self.setBrightnessSmoothFn = dlsym(h, "DisplayServicesSetBrightnessSmooth")
                .map { unsafeBitCast($0, to: SetBrightnessFn.self) }
        } else {
            self.canChangeFn = nil
            self.getBrightnessFn = nil
            self.setBrightnessFn = nil
            self.setBrightnessSmoothFn = nil
        }
    }

    func canChangeBrightness(displayID: CGDirectDisplayID) -> Bool {
        canChangeFn?(displayID) ?? false
    }

    func getBrightness(displayID: CGDirectDisplayID) -> Float? {
        guard let getBrightnessFn else { return nil }
        var value: Float = 0
        let err = getBrightnessFn(displayID, &value)
        guard err == 0, value.isFinite else { return nil }
        return clampBrightness(value)
    }

    func setBrightness(displayID: CGDirectDisplayID, value: Float, smooth: Bool = false) -> Bool {
        let clamped = clampBrightness(value)
        if smooth, let setBrightnessSmoothFn {
            return setBrightnessSmoothFn(displayID, clamped) == 0
        }
        guard let setBrightnessFn else { return false }
        return setBrightnessFn(displayID, clamped) == 0
    }
}

// MARK: - Apple Silicon IOAVService DDC/CI Fallback

final class DDCController {
    private typealias IOAVServiceRef = UnsafeMutableRawPointer
    private typealias CreateWithServiceFn = @convention(c) (CFAllocator?, io_service_t) -> IOAVServiceRef?
    private typealias ReadI2CFn = @convention(c) (IOAVServiceRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias WriteI2CFn = @convention(c) (IOAVServiceRef, UInt32, UInt32, UnsafeRawPointer, UInt32) -> IOReturn

    private let createWithService: CreateWithServiceFn?
    private let readI2C: ReadI2CFn?
    private let writeI2C: WriteI2CFn?

    private struct CachedDDCState {
        var maxLuminance: UInt16 = 100
    }

    private var ddcCache: [CGDirectDisplayID: CachedDDCState] = [:]

    init() {
        let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        if let handle {
            self.createWithService = dlsym(handle, "IOAVServiceCreateWithService")
                .map { unsafeBitCast($0, to: CreateWithServiceFn.self) }
            self.readI2C = dlsym(handle, "IOAVServiceReadI2C")
                .map { unsafeBitCast($0, to: ReadI2CFn.self) }
            self.writeI2C = dlsym(handle, "IOAVServiceWriteI2C")
                .map { unsafeBitCast($0, to: WriteI2CFn.self) }
        } else {
            self.createWithService = nil
            self.readI2C = nil
            self.writeI2C = nil
        }
    }

    func supportsDDC(displayID: CGDirectDisplayID) -> Bool {
        guard CGDisplayIsBuiltin(displayID) == 0 else { return false }
        return findAVService(for: displayID) != nil
    }

    func readLuminance(displayID: CGDirectDisplayID) -> Float? {
        guard let service = findAVService(for: displayID),
              let writeI2C,
              let readI2C else { return nil }
        defer { Unmanaged<AnyObject>.fromOpaque(service).release() }

        let vcpLuminance: UInt8 = 0x10
        var request: [UInt8] = [0x82, 0x01, vcpLuminance, 0]
        request[3] = 0x6E ^ 0x51 ^ request[0] ^ request[1] ^ request[2]

        let writeResult = request.withUnsafeBytes { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
            return writeI2C(service, 0x37, 0x51, base, UInt32(request.count))
        }
        guard writeResult == kIOReturnSuccess else { return nil }

        usleep(40_000)

        var reply = [UInt8](repeating: 0, count: 11)
        let readResult = reply.withUnsafeMutableBytes { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
            return readI2C(service, 0x37, 0x51, base, UInt32(ptr.count))
        }
        guard readResult == kIOReturnSuccess else { return nil }

        guard let parsed = Self.parseLuminanceReply(reply, expectedVCP: vcpLuminance) else { return nil }
        ddcCache[displayID] = CachedDDCState(maxLuminance: parsed.maxValue)
        return parsed.brightness
    }

    static func parseLuminanceReply(
        _ reply: [UInt8],
        expectedVCP: UInt8 = 0x10
    ) -> (maxValue: UInt16, currentValue: UInt16, brightness: Float)? {
        // DDC/CI Get VCP Feature Reply: [0x6E, 0x88, 0x02, rc, vcp, type, mh, ml, sh, sl, checksum]
        guard reply.count >= 11,
              reply[2] == 0x02,
              reply[3] == 0x00,
              reply[4] == expectedVCP else { return nil }

        let expectedChecksum: UInt8 = reply[0..<10].reduce(0x50, ^)
        guard reply[10] == expectedChecksum else { return nil }

        let maxValue = (UInt16(reply[6]) << 8) | UInt16(reply[7])
        let currentValue = (UInt16(reply[8]) << 8) | UInt16(reply[9])
        guard maxValue > 0 else { return nil }

        return (maxValue, currentValue, clampBrightness(Float(currentValue) / Float(maxValue)))
    }

    func writeLuminance(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let service = findAVService(for: displayID),
              let writeI2C else { return false }
        defer { Unmanaged<AnyObject>.fromOpaque(service).release() }

        let maxValue = ddcCache[displayID]?.maxLuminance ?? 100
        let clamped = clampBrightness(value)
        let target = UInt16((clamped * Float(maxValue)).rounded())
        let hi = UInt8((target >> 8) & 0xFF)
        let lo = UInt8(target & 0xFF)

        var packet: [UInt8] = [0x84, 0x03, 0x10, hi, lo, 0]
        packet[5] = 0x6E ^ 0x51 ^ packet[0] ^ packet[1] ^ packet[2] ^ packet[3] ^ packet[4]

        let result = packet.withUnsafeBytes { ptr -> IOReturn in
            guard let base = ptr.baseAddress else { return kIOReturnBadArgument }
            return writeI2C(service, 0x37, 0x51, base, UInt32(packet.count))
        }
        return result == kIOReturnSuccess
    }

    private func findAVService(for displayID: CGDirectDisplayID) -> IOAVServiceRef? {
        guard let createWithService else { return nil }
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return nil }

        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        let targetModel = CGDisplayModelNumber(displayID)
        let targetSerial = CGDisplaySerialNumber(displayID)
        var fallbackExternalService: io_service_t?

        while true {
            let service = IOIteratorNext(iterator)
            if service == 0 { break }

            let location = IORegistryEntryCreateCFProperty(
                service,
                "Location" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? String

            // Skip embedded internal display services.
            if location == "Embedded" {
                IOObjectRelease(service)
                continue
            }

            if let attrs = IORegistryEntryCreateCFProperty(
                service,
                "DisplayAttributes" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any],
               let productAttrs = attrs["ProductAttributes"] as? [String: Any] {
                let productID = (productAttrs["ProductID"] as? NSNumber)?.uint32Value
                let serial = (productAttrs["SerialNumber"] as? NSNumber)?.uint32Value
                let matchesModel = productID == targetModel
                let matchesSerial = targetSerial == 0 || serial == nil || serial == targetSerial
                if matchesModel && matchesSerial {
                    let avService = createWithService(kCFAllocatorDefault, service)
                    IOObjectRelease(service)
                    if let fallbackExternalService {
                        IOObjectRelease(fallbackExternalService)
                    }
                    return avService
                }
            }

            if fallbackExternalService == nil && location == "External" {
                fallbackExternalService = service
            } else {
                IOObjectRelease(service)
            }
        }

        // Fallback when only one external display lacks explicit DisplayAttributes matching.
        if let fallback = fallbackExternalService {
            defer { IOObjectRelease(fallback) }
            if externalOnlineDisplayCount() == 1 {
                return createWithService(kCFAllocatorDefault, fallback)
            }
        }

        return nil
    }

    private func externalOnlineDisplayCount() -> Int {
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, nil, &count)
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        CGGetOnlineDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }.count
    }
}

// MARK: - CoreBrightness Read-Only Bridge

/// Reads CoreBrightness display properties used to follow macOS's adaptive EDR headroom.
/// On macOS 27 PROLED XDR displays, "Automatically adjust brightness" can temporarily lift SDR
/// brightness by requesting EDR headroom (for example 1.2x) and later drop it again. These reads
/// let the backend keep the slider-normalized brightness steady across that transition.
final class CoreBrightnessReader {
    private typealias CopyFn = @convention(c) (AnyObject, Selector, NSString, UInt64) -> Unmanaged<AnyObject>?

    private let client: NSObject?
    private let copyFn: CopyFn?
    private let copySel = NSSelectorFromString("copyPropertyForKey:andDisplay:")

    init() {
        guard dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_NOW) != nil,
              let cls = NSClassFromString("BrightnessSystemClient") as? NSObject.Type,
              cls.instancesRespond(to: copySel),
              let imp = class_getMethodImplementation(cls, copySel) else {
            client = nil
            copyFn = nil
            return
        }
        client = cls.init()
        copyFn = unsafeBitCast(imp, to: CopyFn.self)
    }

    private func number(forKey key: String, displayID: CGDirectDisplayID) -> Float? {
        guard let client, let copyFn,
              let value = copyFn(client, copySel, key as NSString, UInt64(displayID))?.takeRetainedValue() as? NSNumber else {
            return nil
        }
        let floatValue = value.floatValue
        return floatValue.isFinite ? floatValue : nil
    }

    func edrHeadroom(for displayID: CGDirectDisplayID) -> Float? {
        number(forKey: "EDRHeadroom", displayID: displayID)
    }

    func linearBrightness(for displayID: CGDirectDisplayID) -> Float? {
        number(forKey: "DisplayServicesLinearBrightness", displayID: displayID)
    }
}

// MARK: - Adaptive EDR Brightness Normalization

/// Keeps a display's perceived brightness fixed when macOS toggles adaptive EDR headroom.
/// Slider values are normalized to EDR headroom 1.0, and converted back to the physical
/// DisplayServices slider for the current headroom using the display's slider-to-linear curve.
final class AdaptiveBrightnessNormalizer {
    struct State {
        var normalized: Float
        var actual: Float
        var appliedHeadroom: Float
        var hdrHold: Bool
    }

    /// Headroom above this is ordinary HDR content, not adaptive SDR brightness.
    static let maxAdaptiveHeadroom: Float = 1.6
    /// Ignore abrupt rises (HDR window activation ramps headroom much faster than adaptive brightness).
    static let maxRiseStep: Float = 0.05
    private static let hdrReleaseHeadroom: Float = 1.05
    private static let actualChangeThreshold: Float = 0.01
    private static let headroomChangeThreshold: Float = 0.008
    private static let compensationWriteThreshold: Float = 0.0015

    private var states: [CGDirectDisplayID: State] = [:]

    /// Estimate the slider-to-linear-brightness exponent from one observed point.
    static func gamma(raw: Float, linear: Float) -> Float? {
        guard raw > 0.05, raw < 0.985, linear > 0.0005, linear < 0.995 else { return nil }
        let value = logf(linear) / logf(raw)
        guard value.isFinite, value > 0.5, value < 8 else { return nil }
        return value
    }

    static func normalized(raw: Float, headroom: Float, gamma: Float) -> Float {
        let scale = powf(max(headroom, 1), 1 / gamma)
        return clampBrightness(raw * scale)
    }

    static func actual(normalized: Float, headroom: Float, gamma: Float) -> Float {
        let scale = powf(max(headroom, 1), -1 / gamma)
        return clampBrightness(normalized * scale)
    }

    func reset() {
        states.removeAll()
    }

    /// Returns the headroom-normalized slider value for `raw`, compensating the hardware slider
    /// first when the adaptive headroom changed since the previous read.
    func normalizedBrightness(
        for displayID: CGDirectDisplayID,
        raw: Float,
        headroom: Float?,
        gamma: Float,
        writeRaw: (Float) -> Bool
    ) -> Float {
        let observedHeadroom = max(headroom ?? 1, 1)
        guard var state = states[displayID] else {
            let hdrHold = observedHeadroom > Self.maxAdaptiveHeadroom
            let headroom = hdrHold ? 1 : observedHeadroom
            let normalized = Self.normalized(raw: raw, headroom: headroom, gamma: gamma)
            states[displayID] = State(
                normalized: normalized,
                actual: raw,
                appliedHeadroom: headroom,
                hdrHold: hdrHold
            )
            return normalized
        }

        var headroom = state.appliedHeadroom
        if state.hdrHold {
            if observedHeadroom <= Self.hdrReleaseHeadroom {
                state.hdrHold = false
                headroom = max(1, observedHeadroom)
            }
        } else if observedHeadroom > Self.maxAdaptiveHeadroom {
            state.hdrHold = true
        } else if observedHeadroom <= state.appliedHeadroom {
            // Adaptive brightness falling (or holding): follow immediately so there is no visible dip.
            headroom = observedHeadroom
        } else if observedHeadroom <= Self.maxAdaptiveHeadroom,
                  observedHeadroom - state.appliedHeadroom <= Self.maxRiseStep {
            headroom = observedHeadroom
        } else {
            // Too fast to be adaptive brightness: treat as HDR and ignore until headroom releases.
            state.hdrHold = true
        }

        if abs(raw - state.actual) > Self.actualChangeThreshold {
            // Someone changed the real slider (keys, Control Center, MonitorControl): adopt it.
            state.normalized = Self.normalized(raw: raw, headroom: headroom, gamma: gamma)
            state.actual = raw
            state.appliedHeadroom = headroom
            states[displayID] = state
            return state.normalized
        }

        if abs(headroom - state.appliedHeadroom) > Self.headroomChangeThreshold {
            let target = Self.actual(normalized: state.normalized, headroom: headroom, gamma: gamma)
            if abs(target - raw) > Self.compensationWriteThreshold, writeRaw(target) {
                state.actual = target
            } else {
                state.actual = raw
            }
            state.appliedHeadroom = headroom
        } else {
            state.actual = raw
        }
        states[displayID] = state
        return state.normalized
    }

    /// Converts a normalized target slider to the physical DisplayServices slider for the current headroom.
    func actualBrightness(
        for displayID: CGDirectDisplayID,
        normalized: Float,
        headroom: Float?,
        gamma: Float
    ) -> (actual: Float, appliedHeadroom: Float, hdrHold: Bool) {
        let observedHeadroom = max(headroom ?? 1, 1)
        let previous = states[displayID]
        let appliedHeadroom: Float
        let hdrHold: Bool
        if let previous, previous.hdrHold, observedHeadroom > Self.hdrReleaseHeadroom {
            appliedHeadroom = previous.appliedHeadroom
            hdrHold = true
        } else if observedHeadroom > Self.maxAdaptiveHeadroom {
            appliedHeadroom = previous?.appliedHeadroom ?? 1
            hdrHold = true
        } else {
            appliedHeadroom = observedHeadroom
            hdrHold = false
        }
        let actual = Self.actual(normalized: normalized, headroom: appliedHeadroom, gamma: gamma)
        return (actual, appliedHeadroom, hdrHold)
    }

    func recordWrite(
        for displayID: CGDirectDisplayID,
        normalized: Float,
        actual: Float,
        appliedHeadroom: Float,
        hdrHold: Bool
    ) {
        states[displayID] = State(
            normalized: clampBrightness(normalized),
            actual: actual,
            appliedHeadroom: appliedHeadroom,
            hdrHold: hdrHold
        )
    }
}

// MARK: - Composite macOS Backend

public final class MacOSBrightnessBackend: BrightnessBackend {
    private let displayServices = DisplayServicesBridge()
    private let ddcController = DDCController()
    private let coreBrightness = CoreBrightnessReader()
    private let normalizer = AdaptiveBrightnessNormalizer()
    private var cachedGamma: (value: Float, updatedAt: Date)?
    private let gammaCacheTTL: TimeInterval = 0.5

    public init() {}

    public func controllableDisplays() -> [DisplayDescriptor] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(32, nil, &count) == .success, count > 0 else {
            return []
        }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else {
            return []
        }

        let screenNames = screenNamesByDisplayID()
        var descriptors: [DisplayDescriptor] = []

        for id in ids.prefix(Int(count)) {
            let isBuiltIn = CGDisplayIsBuiltin(id) != 0
            let transport: BrightnessTransport
            if displayServices.canChangeBrightness(displayID: id) {
                transport = .displayServices
            } else if !isBuiltIn && ddcController.supportsDDC(displayID: id) {
                transport = .ddc
            } else {
                continue
            }

            let name = screenNames[id] ?? (isBuiltIn ? "Built-in Display" : "External Display")
            let persistentKey: String
            if isBuiltIn {
                persistentKey = "builtin"
            } else {
                let vendor = CGDisplayVendorNumber(id)
                let model = CGDisplayModelNumber(id)
                let serial = CGDisplaySerialNumber(id)
                persistentKey = "ext-\(vendor)-\(model)-\(serial)"
            }

            descriptors.append(
                DisplayDescriptor(
                    id: id,
                    name: name,
                    isBuiltIn: isBuiltIn,
                    transport: transport,
                    persistentKey: persistentKey
                )
            )
        }

        // Keep built-in first, then external displays sorted by name/id for stable UI ordering.
        return descriptors.sorted { lhs, rhs in
            if lhs.isBuiltIn != rhs.isBuiltIn {
                return lhs.isBuiltIn
            }
            if lhs.name != rhs.name {
                return lhs.name < rhs.name
            }
            return lhs.id < rhs.id
        }
    }

    public func readBrightness(for display: DisplayDescriptor) -> Float? {
        switch display.transport {
        case .displayServices:
            guard let raw = displayServices.getBrightness(displayID: display.id) else { return nil }
            let gamma = referenceGamma()
            let headroom = coreBrightness.edrHeadroom(for: display.id)
            return normalizer.normalizedBrightness(
                for: display.id,
                raw: raw,
                headroom: headroom,
                gamma: gamma
            ) { [weak self] newRaw in
                self?.displayServices.setBrightness(displayID: display.id, value: newRaw) ?? false
            }
        case .ddc:
            return ddcController.readLuminance(displayID: display.id)
        }
    }

    @discardableResult
    public func writeBrightness(_ brightness: Float, to display: DisplayDescriptor) -> Bool {
        writeBrightness(brightness, to: display, smooth: false)
    }

    @discardableResult
    public func writeBrightness(_ brightness: Float, to display: DisplayDescriptor, smooth: Bool) -> Bool {
        let clamped = clampBrightness(brightness)
        switch display.transport {
        case .displayServices:
            let gamma = referenceGamma()
            let headroom = coreBrightness.edrHeadroom(for: display.id)
            let conversion = normalizer.actualBrightness(
                for: display.id,
                normalized: clamped,
                headroom: headroom,
                gamma: gamma
            )
            let didWrite = displayServices.setBrightness(
                displayID: display.id,
                value: conversion.actual,
                smooth: smooth
            )
            if didWrite {
                normalizer.recordWrite(
                    for: display.id,
                    normalized: clamped,
                    actual: conversion.actual,
                    appliedHeadroom: conversion.appliedHeadroom,
                    hdrHold: conversion.hdrHold
                )
            }
            return didWrite
        case .ddc:
            return ddcController.writeLuminance(displayID: display.id, value: clamped)
        }
    }

    /// Shared slider-to-linear exponent across active DisplayServices displays. Using the geometric
    /// mean keeps both the built-in and external display within half the EDR step when one is sharper.
    /// Cached briefly so 60 Hz brightness ramps avoid repeatedly querying CoreBrightness.
    private func referenceGamma() -> Float {
        let now = Date()
        if let cached = cachedGamma, now.timeIntervalSince(cached.updatedAt) < gammaCacheTTL {
            return cached.value
        }
        let ids = displayServiceDisplayIDs()
        var gammas: [Float] = []
        for id in ids {
            guard let raw = displayServices.getBrightness(displayID: id),
                  let linear = coreBrightness.linearBrightness(for: id),
                  let gamma = AdaptiveBrightnessNormalizer.gamma(raw: raw, linear: linear) else { continue }
            gammas.append(gamma)
        }
        let result: Float
        if gammas.isEmpty {
            result = 2.2
        } else {
            let meanLog = gammas.reduce(Float(0)) { $0 + logf($1) } / Float(gammas.count)
            result = expf(meanLog)
        }
        cachedGamma = (result, now)
        return result
    }

    private func displayServiceDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(16, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).filter { displayServices.canChangeBrightness(displayID: $0) }
    }

    private func screenNamesByDisplayID() -> [CGDirectDisplayID: String] {
        var result: [CGDirectDisplayID: String] = [:]
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        let screens: [NSScreen]
        if Thread.isMainThread {
            screens = NSScreen.screens
        } else {
            screens = DispatchQueue.main.sync { NSScreen.screens }
        }
        for screen in screens {
            if let num = screen.deviceDescription[key] as? NSNumber {
                result[CGDirectDisplayID(num.uint32Value)] = screen.localizedName
            }
        }
        return result
    }
}
