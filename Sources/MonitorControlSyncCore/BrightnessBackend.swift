import AppKit
import CoreGraphics
import Foundation
import IOKit

public protocol BrightnessBackend: AnyObject {
    func controllableDisplays() -> [DisplayDescriptor]
    func readBrightness(for display: DisplayDescriptor) -> Float?
    @discardableResult
    func writeBrightness(_ brightness: Float, to display: DisplayDescriptor) -> Bool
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
        } else {
            self.canChangeFn = nil
            self.getBrightnessFn = nil
            self.setBrightnessFn = nil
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

    func setBrightness(displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let setBrightnessFn else { return false }
        let err = setBrightnessFn(displayID, clampBrightness(value))
        return err == 0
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

        // DDC/CI Get VCP Feature Reply: [0x6E, 0x88, 0x02, rc, vcp, type, mh, ml, sh, sl, checksum]
        guard reply[2] == 0x02, reply[3] == 0x00, reply[4] == vcpLuminance else { return nil }

        let maxValue = (UInt16(reply[6]) << 8) | UInt16(reply[7])
        let currentValue = (UInt16(reply[8]) << 8) | UInt16(reply[9])
        guard maxValue > 0 else { return nil }

        ddcCache[displayID] = CachedDDCState(maxLuminance: maxValue)
        return clampBrightness(Float(currentValue) / Float(maxValue))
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

// MARK: - Composite macOS Backend

public final class MacOSBrightnessBackend: BrightnessBackend {
    private let displayServices = DisplayServicesBridge()
    private let ddcController = DDCController()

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
            return displayServices.getBrightness(displayID: display.id)
        case .ddc:
            return ddcController.readLuminance(displayID: display.id)
        }
    }

    @discardableResult
    public func writeBrightness(_ brightness: Float, to display: DisplayDescriptor) -> Bool {
        let clamped = clampBrightness(brightness)
        switch display.transport {
        case .displayServices:
            return displayServices.setBrightness(displayID: display.id, value: clamped)
        case .ddc:
            return ddcController.writeLuminance(displayID: display.id, value: clamped)
        }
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
