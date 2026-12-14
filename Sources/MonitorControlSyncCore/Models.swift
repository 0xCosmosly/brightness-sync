import CoreGraphics
import Foundation

public enum BrightnessTransport: String, Codable, Sendable, Equatable {
    case displayServices
    case ddc
}

public struct DisplayDescriptor: Identifiable, Equatable, Sendable {
    public let id: CGDirectDisplayID
    public let name: String
    public let isBuiltIn: Bool
    public let transport: BrightnessTransport
    public let persistentKey: String

    public init(
        id: CGDirectDisplayID,
        name: String,
        isBuiltIn: Bool,
        transport: BrightnessTransport,
        persistentKey: String
    ) {
        self.id = id
        self.name = name
        self.isBuiltIn = isBuiltIn
        self.transport = transport
        self.persistentKey = persistentKey
    }
}

public struct DisplayStatus: Identifiable, Equatable, Sendable {
    public let descriptor: DisplayDescriptor
    public let brightness: Float

    public var id: CGDirectDisplayID { descriptor.id }

    public init(descriptor: DisplayDescriptor, brightness: Float) {
        self.descriptor = descriptor
        self.brightness = brightness
    }
}

public protocol BrightnessStore: AnyObject {
    var lastBrightness: Float? { get set }
    var lastSourceName: String? { get set }
    var lastUpdatedAt: Date? { get set }
    var syncEnabled: Bool { get set }
}

public final class UserDefaultsBrightnessStore: BrightnessStore {
    private enum Keys {
        static let lastBrightness = "MonitorControlSync.lastBrightness"
        static let hasLastBrightness = "MonitorControlSync.hasLastBrightness"
        static let lastSourceName = "MonitorControlSync.lastSourceName"
        static let lastUpdatedAt = "MonitorControlSync.lastUpdatedAt"
        static let syncEnabled = "MonitorControlSync.syncEnabled"
    }

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var lastBrightness: Float? {
        get {
            guard defaults.bool(forKey: Keys.hasLastBrightness) else { return nil }
            return clampBrightness(defaults.float(forKey: Keys.lastBrightness))
        }
        set {
            if let value = newValue {
                defaults.set(true, forKey: Keys.hasLastBrightness)
                defaults.set(clampBrightness(value), forKey: Keys.lastBrightness)
            } else {
                defaults.set(false, forKey: Keys.hasLastBrightness)
                defaults.removeObject(forKey: Keys.lastBrightness)
            }
        }
    }

    public var lastSourceName: String? {
        get { defaults.string(forKey: Keys.lastSourceName) }
        set { defaults.set(newValue, forKey: Keys.lastSourceName) }
    }

    public var lastUpdatedAt: Date? {
        get { defaults.object(forKey: Keys.lastUpdatedAt) as? Date }
        set { defaults.set(newValue, forKey: Keys.lastUpdatedAt) }
    }

    public var syncEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.syncEnabled) == nil {
                return true
            }
            return defaults.bool(forKey: Keys.syncEnabled)
        }
        set {
            defaults.set(newValue, forKey: Keys.syncEnabled)
        }
    }
}

@inlinable
public func clampBrightness(_ value: Float) -> Float {
    min(max(value, 0.0), 1.0)
}
