import Foundation

/// The computers a profile is made for. It decides how keys are named and which shortcuts are checked.
public enum Platform: String, Codable, Sendable, CaseIterable {
    case mac, windows, both

    public var name: String {
        switch self {
        case .mac: "Mac"
        case .windows: "Windows"
        case .both: "Both"
        }
    }
}

public struct Modifiers: OptionSet, Hashable, Codable, Sendable {
    public let rawValue: UInt8
    public init(rawValue: UInt8) { self.rawValue = rawValue }

    // Same bits as a USB keyboard's left-hand modifiers.
    public static let control = Modifiers(rawValue: 1)
    public static let shift = Modifiers(rawValue: 2)
    public static let option = Modifiers(rawValue: 4)
    public static let command = Modifiers(rawValue: 8)
    public static let all: Modifiers = [.control, .shift, .option, .command]

    public var symbols: String {
        (contains(.control) ? "⌃" : "") + (contains(.option) ? "⌥" : "") + (contains(.shift) ? "⇧" : "")
            + (contains(.command) ? "⌘" : "")
    }

    /// How each modifier is written on a Windows keyboard.
    var windowsNames: [String] {
        [(Modifiers.control, "Ctrl"), (.option, "Alt"), (.shift, "Shift"), (.command, "Win")].filter { contains($0.0) }.map(\.1)
    }

    /// The left-hand modifier keys as key codes, for macros.
    var usages: [UInt8] { (0..<4).filter { rawValue & (1 << $0) != 0 }.map { 0xE0 + UInt8($0) } }

    public var carbon: UInt32 {
        (contains(.command) ? 1 << 8 : 0) | (contains(.shift) ? 1 << 9 : 0)
            | (contains(.option) ? 1 << 11 : 0) | (contains(.control) ? 1 << 12 : 0)
    }

    public init(carbon: Int) {
        var m: Modifiers = []
        if carbon & (1 << 8) != 0 { m.insert(.command) }
        if carbon & (1 << 9) != 0 { m.insert(.shift) }
        if carbon & (1 << 11) != 0 { m.insert(.option) }
        if carbon & (1 << 12) != 0 { m.insert(.control) }
        self = m
    }

    /// From NSEvent or CGEvent flags, which share these bits.
    public init(cocoa: Int) {
        var m: Modifiers = []
        if cocoa & (1 << 17) != 0 { m.insert(.shift) }
        if cocoa & (1 << 18) != 0 { m.insert(.control) }
        if cocoa & (1 << 19) != 0 { m.insert(.option) }
        if cocoa & (1 << 20) != 0 { m.insert(.command) }
        self = m
    }
}

/// A key identified by its USB code, with the matching macOS key code.
public struct Key: Hashable, Sendable, Identifiable {
    public let usage: UInt8
    /// Nil for keys only Windows knows.
    public let macCode: Int?
    public let name: String
    public var id: UInt8 { usage }

    public static let all: [Key] = {
        var keys: [Key] = []
        let letters = [0, 11, 8, 2, 14, 3, 5, 4, 34, 38, 40, 37, 46, 45, 31, 35, 12, 15, 1, 17, 32, 9, 13, 7, 16, 6]
        for (i, code) in letters.enumerated() {
            keys.append(Key(usage: UInt8(4 + i), macCode: code, name: String(UnicodeScalar(UInt8(65 + i)))))
        }
        for (i, code) in [18, 19, 20, 21, 23, 22, 26, 28, 25, 29].enumerated() {
            keys.append(Key(usage: UInt8(0x1E + i), macCode: code, name: String((i + 1) % 10)))
        }
        for (i, code) in [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].enumerated() {
            keys.append(Key(usage: UInt8(0x3A + i), macCode: code, name: "F\(i + 1)"))
        }
        for (i, code) in [105, 107, 113, 106, 64, 79, 80, 90].enumerated() {
            keys.append(Key(usage: UInt8(0x68 + i), macCode: code, name: "F\(i + 13)"))
        }
        let named: [(UInt8, Int, String)] = [
            (0x28, 36, "Return"), (0x29, 53, "Esc"), (0x2A, 51, "Delete"), (0x2B, 48, "Tab"), (0x2C, 49, "Space"),
            (0x2D, 27, "-"), (0x2E, 24, "="), (0x2F, 33, "["), (0x30, 30, "]"), (0x31, 42, "\\"), (0x33, 41, ";"),
            (0x34, 39, "'"), (0x35, 50, "`"), (0x36, 43, ","), (0x37, 47, "."), (0x38, 44, "/"),
            (0x52, 126, "↑"), (0x51, 125, "↓"), (0x50, 123, "←"), (0x4F, 124, "→"),
            (0x4A, 115, "Home"), (0x4D, 119, "End"), (0x4B, 116, "Page Up"), (0x4E, 121, "Page Down"),
            (0x4C, 117, "Forward Delete"), (0x49, 114, "Help"), (0x53, 71, "Clear"),
            (0x62, 82, "Keypad 0"), (0x59, 83, "Keypad 1"), (0x5A, 84, "Keypad 2"), (0x5B, 85, "Keypad 3"),
            (0x5C, 86, "Keypad 4"), (0x5D, 87, "Keypad 5"), (0x5E, 88, "Keypad 6"), (0x5F, 89, "Keypad 7"),
            (0x60, 91, "Keypad 8"), (0x61, 92, "Keypad 9"), (0x63, 65, "Keypad ."), (0x54, 75, "Keypad /"),
            (0x55, 67, "Keypad *"), (0x56, 78, "Keypad -"), (0x57, 69, "Keypad +"), (0x58, 76, "Keypad Enter"),
        ]
        let windowsOnly: [(UInt8, String)] = [(0x46, "Print Screen"), (0x47, "Scroll Lock"), (0x48, "Pause"), (0x65, "Menu")]
        return keys + named.map { Key(usage: $0.0, macCode: $0.1, name: $0.2) }
            + windowsOnly.map { Key(usage: $0.0, macCode: nil, name: $0.1) }
    }()

    public static func all(on platform: Platform) -> [Key] { platform == .mac ? all.filter { $0.macCode != nil } : all }

    private static let windowsNames: [UInt8: String] = [
        0x28: "Enter", 0x2A: "Backspace", 0x4C: "Delete", 0x49: "Insert", 0x53: "Num Lock",
    ]

    public func name(on platform: Platform) -> String { platform == .windows ? Self.windowsNames[usage] ?? name : name }

    private static let byUsage = Dictionary(uniqueKeysWithValues: all.map { ($0.usage, $0) })
    private static let byMacCode = Dictionary(uniqueKeysWithValues: all.compactMap { k in k.macCode.map { ($0, k) } })

    public static func usage(_ usage: UInt8) -> Key? { byUsage[usage] }
    public static func mac(_ code: Int) -> Key? { byMacCode[code] }
    public static func named(_ name: String) -> Key? { all.first { $0.name.caseInsensitiveCompare(name) == .orderedSame } }
}

public struct Shortcut: Hashable, Codable, Sendable {
    public var modifiers: Modifiers
    /// 0 when the shortcut is only modifier keys.
    public var usage: UInt8

    public init(_ modifiers: Modifiers, usage: UInt8) {
        self.modifiers = modifiers
        self.usage = usage
    }

    public init?(_ modifiers: Modifiers, macCode: Int) {
        guard let key = Key.mac(macCode) else { return nil }
        self.init(modifiers, usage: key.usage)
    }

    public init?(_ modifiers: Modifiers, _ name: String) {
        guard let key = Key.named(name) else { return nil }
        self.init(modifiers, usage: key.usage)
    }

    public var key: Key? { Key.usage(usage) }
    public var isValid: Bool { usage == 0 ? !modifiers.isEmpty : key != nil }
    public var display: String { display(on: .mac) }

    public func display(on platform: Platform) -> String {
        let name = usage == 0 ? nil : key?.name(on: platform) ?? String(format: "Key %02X", usage)
        if platform == .windows { return (modifiers.windowsNames + (name.map { [$0] } ?? [])).joined(separator: "+") }
        return modifiers.symbols + (name ?? "")
    }

    /// The same shortcut with ⌘ and Ctrl traded, which is how most Mac and Windows shortcuts differ.
    public func converted(to platform: Platform) -> Shortcut {
        let (from, to): (Modifiers, Modifiers) = platform == .windows ? (.command, .control) : (.control, .command)
        guard platform != .both, modifiers.contains(from), !modifiers.contains(to) else { return self }
        return Shortcut(modifiers.subtracting(from).union(to), usage: usage)
    }
}
