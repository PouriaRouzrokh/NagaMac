import Foundation

public enum WheelMode: UInt8, Codable, Sendable, CaseIterable {
    case tactile = 0, freeSpin = 1, precision = 2

    public var name: String {
        switch self {
        case .tactile: "Tactile"
        case .freeSpin: "Free spin"
        case .precision: "Precision tactile"
        }
    }
    var bit: UInt8 { 1 << rawValue }
}

public enum PollingRate: UInt8, Codable, Sendable, CaseIterable {
    case hz125 = 8, hz500 = 2, hz1000 = 1
    public var hertz: Int { 1000 / Int(rawValue) }
}

public enum LightZone: UInt8, Codable, Sendable, CaseIterable {
    case wheel = 1, logo = 4, sidePlate = 5

    public var name: String {
        switch self {
        case .wheel: "Scroll wheel"
        case .logo: "Logo"
        case .sidePlate: "Side buttons"
        }
    }
}

public struct RGB: Hashable, Codable, Sendable {
    public var red: UInt8, green: UInt8, blue: UInt8
    public init(red: UInt8, green: UInt8, blue: UInt8) { self.red = red; self.green = green; self.blue = blue }
    var bytes: [UInt8] { [red, green, blue] }
}

public enum LightEffect: Hashable, Codable, Sendable {
    case off, spectrum, wave
    case solid(RGB)
    case breathing(RGB)

    /// Everything after the profile and zone bytes.
    var payload: [UInt8] {
        switch self {
        case .off: [0, 0, 0, 0]
        case .solid(let c): [1, 0, 0, 1] + c.bytes
        case .breathing(let c): [2, 1, 0, 1] + c.bytes
        case .spectrum: [3, 0, 0, 0]
        case .wave: [4, 1, 0x28, 0]
        }
    }

    init?(reply b: [UInt8]) {
        let color = RGB(red: b[6], green: b[7], blue: b[8])
        switch b[2] {
        case 0: self = .off
        case 1: self = .solid(color)
        case 2: self = .breathing(color)
        case 3: self = .spectrum
        case 4: self = .wave
        default: return nil
        }
    }
}

public struct DPIStages: Hashable, Codable, Sendable {
    public static let minimum = 100
    public static let maxCount = 5

    public var values: [Int]
    /// Counted from 1.
    public var active: Int

    public init(values: [Int], active: Int) {
        self.values = values
        self.active = active
    }

    /// The stages these mice come with. Kept slowest first in the mouse, so "DPI up" always means faster.
    public static let factory = DPIStages(values: [400, 800, 1600, 3200, 6400], active: 3)

    /// Slowest first, with the same speed still in use.
    public var sorted: DPIStages {
        let order = values.indices.sorted { (values[$0], $0) < (values[$1], $1) }
        return DPIStages(values: order.map { values[$0] }, active: (order.firstIndex(of: active - 1) ?? 0) + 1)
    }

    /// Moves every speed into the range a mouse accepts.
    public func limited(to maxDPI: Int) -> DPIStages {
        DPIStages(values: values.map { min(max($0, Self.minimum), maxDPI) }, active: active)
    }

    public func isValid(maxDPI: Int) -> Bool {
        (1...Self.maxCount).contains(values.count) && values.allSatisfy((Self.minimum...maxDPI).contains) && (1...values.count).contains(active)
    }
}

/// The settings kept separately in each onboard profile. Nil means the mouse doesn't have that setting.
public struct ProfileSettings: Hashable, Sendable {
    public var stages: DPIStages
    public var polling: PollingRate
    public var wheelMode: WheelMode?
    public var wheelCycle: Set<WheelMode>?
    public var scrollAcceleration: Bool?
    public var smartReel: Bool?
    public var brightness: Int?
    public var lights: [LightZone: LightEffect]
}

/// What the mouse says about itself. Nil means it doesn't say.
public struct DeviceInfo: Hashable, Sendable {
    public var firmware: String
    public var plate: SidePlate?
    public var battery: Int?
    public var charging: Bool
    public var sleepSeconds: Int?
    public var lowBatteryPercent: Int?
    public var isWireless: Bool
}

public struct ButtonSlot: Hashable, Sendable {
    public var button: MouseButton
    public var layer: Layer
    public init(_ button: MouseButton, _ layer: Layer) { self.button = button; self.layer = layer }
}
