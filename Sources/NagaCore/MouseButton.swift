import Foundation

public enum SidePlate: UInt8, Codable, Sendable, CaseIterable {
    case none = 0, two = 1, twelve = 3, six = 4

    public var name: String {
        switch self {
        case .none: "No side plate"
        case .two: "2-button plate"
        case .six: "6-button plate"
        case .twelve: "12-button plate"
        }
    }

    public var buttons: [MouseButton] {
        switch self {
        case .none: []
        case .two: [.forward, .back]
        case .six: (0x50...0x55).compactMap(MouseButton.init)
        case .twelve: (0x40...0x4B).compactMap(MouseButton.init)
        }
    }
}

public enum Layer: UInt8, Codable, Sendable, CaseIterable {
    case normal = 0, hypershift = 1
}

/// A physical control, identified by the number the mouse uses for it.
public struct MouseButton: Hashable, Codable, Sendable, Identifiable {
    public let id: UInt8

    public static let left = MouseButton(unchecked: 0x01), right = MouseButton(unchecked: 0x02)
    public static let wheelClick = MouseButton(unchecked: 0x03)
    public static let back = MouseButton(unchecked: 0x04), forward = MouseButton(unchecked: 0x05)
    public static let wheelUp = MouseButton(unchecked: 0x09), wheelDown = MouseButton(unchecked: 0x0A)
    public static let dpiFront = MouseButton(unchecked: 0x0B), dpiRear = MouseButton(unchecked: 0x0C)
    public static let profile = MouseButton(unchecked: 0x0E)
    public static let tiltLeft = MouseButton(unchecked: 0x34), tiltRight = MouseButton(unchecked: 0x35)
    public static let ringFinger = MouseButton(unchecked: 0x39)
    public static let scrollMode = MouseButton(unchecked: 0x6A), aiPrompt = MouseButton(unchecked: 0x80)
    public static let topFront = MouseButton(unchecked: 0x6D), topRear = MouseButton(unchecked: 0x60)

    private init(unchecked id: UInt8) { self.id = id }

    public init?(id: UInt8) {
        guard Self.names[id] != nil else { return nil }
        self.id = id
    }

    private init?(_ id: Int) { self.init(id: UInt8(id)) }

    public var name: String { Self.names[id] ?? "Button" }

    /// Counted from 0 on the 12-button plate.
    var sideNumber: Int? { (0x40...0x4B).contains(id) ? Int(id) - 0x40 : nil }

    /// Left click stays put, so the Mac can always be used.
    public var isLocked: Bool { self == .left }

    private static let names: [UInt8: String] = {
        var n: [UInt8: String] = [
            0x01: "Left click", 0x02: "Right click", 0x03: "Wheel click", 0x04: "Side rear", 0x05: "Side front",
            0x09: "Wheel up", 0x0A: "Wheel down", 0x0B: "DPI front", 0x0C: "DPI rear", 0x0E: "Profile button",
            0x34: "Tilt left", 0x35: "Tilt right", 0x39: "Ring finger", 0x6A: "Scroll mode", 0x80: "AI Prompt Master",
            0x60: "Top rear", 0x6D: "Top front",
        ]
        for i in 0..<12 { n[UInt8(0x40 + i)] = "Side \(i + 1)" }
        for i in 0..<6 { n[UInt8(0x50 + i)] = "Side \(i + 1)" }
        return n
    }()

    /// What the button does out of the box, as read from the mouse.
    public var factoryBytes: [UInt8] {
        func pad(_ b: [UInt8]) -> [UInt8] { b + Array(repeating: 0, count: 7 - b.count) }
        let numberRow: [UInt8] = Array(0x1E...0x27) + [0x2D, 0x2E]
        switch id {
        case 0x01...0x05, 0x09, 0x0A: return pad([1, 1, id])
        case 0x0B: return pad([6, 1, 1])
        case 0x0C: return pad([6, 1, 2])
        case 0x0E: return pad([7, 1, 4])
        case 0x34: return pad([0x0E, 1, 0x68, 0, 0x14])
        case 0x35: return pad([0x0E, 1, 0x69, 0, 0x14])
        case 0x39: return pad([0x0C, 1, 0x39])
        case 0x40...0x4B: return pad([2, 1, 0, numberRow[Int(id - 0x40)]])
        case 0x50...0x55: return pad([2, 1, 0, numberRow[Int(id - 0x50)]])
        case 0x60: return pad([6, 1, 6])
        case 0x6A: return pad([0x12, 1, 1])
        case 0x6D: return pad([0x12, 1, 4])
        default: return pad([0, 1])
        }
    }
}
