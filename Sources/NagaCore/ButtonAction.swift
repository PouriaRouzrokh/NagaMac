import Foundation

public enum MouseFunction: UInt8, Codable, Sendable, CaseIterable {
    case left = 1, right = 2, middle = 3, back = 4, forward = 5, scrollUp = 9, scrollDown = 0x0A
    case scrollLeft = 0x68, scrollRight = 0x69

    public var name: String {
        switch self {
        case .left: "Left click"
        case .right: "Right click"
        case .middle: "Middle click"
        case .back: "Back"
        case .forward: "Forward"
        case .scrollUp: "Scroll up"
        case .scrollDown: "Scroll down"
        case .scrollLeft: "Scroll left"
        case .scrollRight: "Scroll right"
        }
    }
}

public enum MediaKey: UInt16, Codable, Sendable, CaseIterable {
    case playPause = 0xCD, next = 0xB5, previous = 0xB6, volumeUp = 0xE9, volumeDown = 0xEA, mute = 0xE2
    case brightnessUp = 0x6F, brightnessDown = 0x70

    public var name: String {
        switch self {
        case .playPause: "Play or pause"
        case .next: "Next track"
        case .previous: "Previous track"
        case .volumeUp: "Volume up"
        case .volumeDown: "Volume down"
        case .mute: "Mute"
        case .brightnessUp: "Brightness up"
        case .brightnessDown: "Brightness down"
        }
    }
}

/// What a button does. Every case is stored in the mouse as seven bytes: kind, data length, five data bytes.
public enum ButtonAction: Hashable, Sendable {
    case off
    case shortcut(Shortcut)
    /// The same keys pressed twice in a row. Plays a small macro kept in the mouse, so it works on any computer.
    case doublePress(Shortcut)
    case mouse(MouseFunction)
    case doubleClick
    case media(MediaKey)
    case dpiUp, dpiDown, dpiCycle
    case dpiStage(Int)
    /// Changes to this DPI while the button is held.
    case sniper(Int)
    case nextWheelMode
    /// The Naga V2 Pro's own version, which steps through the wheel settings kept in the mouse.
    case nextWheelStage
    case hypershift
    case nextProfile
    case profile(Int)
    /// Something this app has no name for. Kept exactly as it was.
    case other([UInt8])

    public var bytes: [UInt8] {
        let b: [UInt8]
        switch self {
        case .off: b = [0, 0]
        case .shortcut(let s): b = [2, 2, s.modifiers.rawValue, s.usage]
        case .doublePress(let s): b = [3, 3, 0x40 | s.modifiers.rawValue, s.usage, 1]
        case .mouse(.scrollLeft): b = [0x0E, 1, 0x68, 0, 0x14]
        case .mouse(.scrollRight): b = [0x0E, 1, 0x69, 0, 0x14]
        case .mouse(let f): b = [1, 1, f.rawValue]
        case .doubleClick: b = [0x0B, 1, 1]
        case .media(let m): b = [0x0A, 2, UInt8(m.rawValue >> 8), UInt8(m.rawValue & 0xFF)]
        case .dpiUp: b = [6, 1, 1]
        case .dpiDown: b = [6, 1, 2]
        case .dpiCycle: b = [6, 1, 6]
        case .dpiStage(let n): b = [6, 2, 3, UInt8(n)]
        case .sniper(let dpi): b = [6, 5, 5, UInt8(dpi >> 8), UInt8(dpi & 0xFF), UInt8(dpi >> 8), UInt8(dpi & 0xFF)]
        case .nextWheelMode: b = [0x12, 1, 1]
        case .nextWheelStage: b = [0x12, 1, 4]
        case .hypershift: b = [0x0C, 1, 1]
        case .nextProfile: b = [7, 1, 4]
        case .profile(let n): b = [7, 2, 3, UInt8(n)]
        case .other(let raw): b = raw
        }
        return b + Array(repeating: 0, count: 7 - b.count)
    }

    public init(bytes b: [UInt8]) {
        precondition(b.count == 7)
        switch (b[0], b[2]) {
        case (0, _): self = .off
        case (1, _) where MouseFunction(rawValue: b[2]) != nil: self = .mouse(MouseFunction(rawValue: b[2])!)
        case (2, _) where Shortcut(Modifiers(rawValue: b[2]), usage: b[3]).isValid:
            self = .shortcut(Shortcut(Modifiers(rawValue: (b[2] & 0x0F) | (b[2] >> 4)), usage: b[3]))
        case (3, 0x40...0x4F) where b[4] == 1 && Shortcut(Modifiers(rawValue: b[2] & 0x0F), usage: b[3]).isValid:
            self = .doublePress(Shortcut(Modifiers(rawValue: b[2] & 0x0F), usage: b[3]))
        case (0x0B, 1): self = .doubleClick
        case (0x0A, _):
            if let m = MediaKey(rawValue: UInt16(b[2]) << 8 | UInt16(b[3])) { self = .media(m) } else { self = .other(b) }
        case (6, 1): self = .dpiUp
        case (6, 2): self = .dpiDown
        case (6, 6): self = .dpiCycle
        case (6, 3): self = .dpiStage(Int(b[3]))
        case (6, 5): self = .sniper(Int(b[3]) << 8 | Int(b[4]))
        case (0x0E, 0x68) where b[1] == 1: self = .mouse(.scrollLeft)
        case (0x0E, 0x69) where b[1] == 1: self = .mouse(.scrollRight)
        case (0x12, 1): self = .nextWheelMode
        case (0x12, 4): self = .nextWheelStage
        case (0x0C, _): self = .hypershift
        case (7, 4): self = .nextProfile
        case (7, 3): self = .profile(Int(b[3]))
        default: self = .other(b)
        }
    }

    /// The macro this action plays: its number, which is made from the keys, and its steps.
    public var macro: (id: UInt16, steps: [UInt8])? {
        guard case .doublePress(let s) = self else { return nil }
        let isPlain = s.usage != 0
        let held = isPlain ? s.modifiers.usages : [], tapped = isPlain ? [s.usage] : s.modifiers.usages
        // Steps are 1 for a key going down, 2 for a key going up, and 11 for a wait in milliseconds.
        func keys(_ step: UInt8, _ usages: [UInt8]) -> [UInt8] { usages.flatMap { [step, $0] as [UInt8] } }
        var steps = keys(1, held)
        steps += keys(1, tapped) + [0x11, 30] + keys(2, tapped)
        steps += [0x11, 70]
        steps += keys(1, tapped) + [0x11, 30] + keys(2, tapped)
        steps += keys(2, held)
        return (UInt16(bytes[2]) << 8 | UInt16(bytes[3]), steps)
    }

    public var name: String { name(on: .mac) }

    private static func stageName(_ n: Int, _ stages: DPIStages?) -> String {
        guard let v = stages?.values, v.indices.contains(n - 1) else { return "DPI stage \(n)" }
        return "\(v[n - 1].formatted()) DPI"
    }

    public func name(on platform: Platform, stages: DPIStages? = nil) -> String {
        switch self {
        case .off: "Does nothing"
        case .shortcut(let s): s.display(on: platform)
        case .doublePress(let s): s.display(on: platform) + " twice"
        case .mouse(let f): f.name
        case .doubleClick: "Double click"
        case .media(let m): m.name
        case .dpiUp: "DPI up"
        case .dpiDown: "DPI down"
        case .dpiCycle: "Cycle DPI"
        case .dpiStage(let n): Self.stageName(n, stages)
        case .sniper(let dpi): "Sniper \(dpi)"
        case .nextWheelMode, .nextWheelStage: "Next wheel mode"
        case .hypershift: "Hypershift"
        case .nextProfile: "Next profile"
        case .profile(let n): "Profile \(n)"
        case .other: "Custom"
        }
    }
}
