import Foundation

/// Works out from key events whether keys, or modifier keys on their own, were pressed once or twice.
public struct PressCapture: Sendable {
    public enum Press: Hashable, Sendable { case once(Shortcut), twice(Shortcut) }

    /// The longest pause between two presses that still counts as twice.
    public static let window = 0.5

    private var last: (shortcut: Shortcut, end: TimeInterval)?
    private var held: Modifiers = []
    private var heldSince: TimeInterval = 0
    /// Every modifier in this hold, and whether a key was pressed during it.
    private var peak: Modifiers = []
    private var hadKey = false

    public init() {}

    public mutating func key(_ shortcut: Shortcut, at time: TimeInterval) -> Press {
        hadKey = true
        return press(shortcut, from: time, to: time)
    }

    /// Modifier keys count when they're let go without another key in between.
    public mutating func modifiers(_ now: Modifiers, at time: TimeInterval) -> Press? {
        if held.isEmpty, !now.isEmpty { (peak, hadKey, heldSince) = ([], false, time) }
        held = now
        peak.formUnion(now)
        guard now.isEmpty, !peak.isEmpty, !hadKey else { return nil }
        defer { peak = [] }
        return press(Shortcut(peak, usage: 0), from: heldSince, to: time)
    }

    private mutating func press(_ s: Shortcut, from start: TimeInterval, to end: TimeInterval) -> Press {
        if let l = last, l.shortcut == s, start - l.end <= Self.window { last = nil; return .twice(s) }
        last = (s, end)
        return .once(s)
    }
}

/// Lets a shortcut be entered one key at a time: tap ⌃, let go, tap ←. macOS keeps shortcuts it uses itself, such as ⌃←,
/// from being recorded in one go, but it lets the separate keys through.
public struct StepEntry: Sendable {
    private var tapped: Modifiers = []

    public init() {}

    public mutating func add(_ press: PressCapture.Press) -> PressCapture.Press {
        switch press {
        case .once(let s) where s.usage == 0:
            tapped.formUnion(s.modifiers)
            return .once(Shortcut(tapped, usage: 0))
        case .once(let s): return .once(joined(s))
        case .twice(let s): return .twice(s.usage == 0 ? s : joined(s))
        }
    }

    /// Keys pressed together with their modifiers are taken as they are.
    private func joined(_ s: Shortcut) -> Shortcut { s.modifiers.isEmpty ? Shortcut(tapped, usage: s.usage) : s }
}
