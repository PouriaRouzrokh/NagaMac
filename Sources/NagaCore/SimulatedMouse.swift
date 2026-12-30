#if DEBUG
import Foundation

/// A mouse that exists only in memory and answers commands the way the real one does. It stands in for models nobody here owns,
/// in the unit tests and in the app's demo.
public final class SimulatedMouse: MouseLink, @unchecked Sendable {
    public let model: MouseModel
    public let isWireless: Bool
    public let serial: String
    public var plate = SidePlate.twelve
    public var battery: UInt8 = 209
    public var isAsleep = false
    /// Seconds each answer takes.
    public var delay = 0.0
    /// Writes arrive, but the mouse isn't heard from again.
    public var dropsAnswersToWrites = false

    private struct Bank { var values: [UInt16: [UInt8]] = [:]; var buttons: [ButtonSlot: [UInt8]] = [:] }
    private var banks: [Int: Bank]
    private var assigned: Set<Int> = [1]
    private var active = 1
    private var shared: [UInt16: [UInt8]] = [0x0783: [1, 0x2C], 0x0781: [0x33], 0x0085: [1]]
    private var macros: [(id: UInt16, steps: [UInt8])] = []
    /// What each button really does now, which on some mice lags behind what's stored.
    public private(set) var live: [ButtonSlot: [UInt8]]
    private let lock = NSLock()
    private var hasDropped = false

    public init(_ model: MouseModel, serial: String = "SIM0000001", isWireless: Bool = true) {
        self.model = model
        self.serial = serial
        self.isWireless = isWireless
        var bank = Bank()
        bank.buttons = model.factoryLayout.mapValues(model.toMouse)
        bank.values = [0x008E: [1], 0x02B0: [0], 0x158B: [7], 0x0296: [0], 0x0297: [0]]
        for zone in [1, 4, 5] as [UInt16] { bank.values[0x8200 | zone] = [3, 0, 0, 0]; bank.values[0x8400 | zone] = [85] }
        var stages: [UInt8] = [3, 5]
        for (i, dpi) in DPIStages.factory.values.enumerated() {
            let high = UInt8(dpi >> 8), low = UInt8(dpi & 0xFF)
            stages += [UInt8(i + 1), high, low, high, low, 0, 0]
        }
        bank.values[0x0486] = stages
        banks = Dictionary(uniqueKeysWithValues: (0...5).map { ($0, bank) })
        live = bank.buttons
    }

    public func send(_ cls: UInt8, _ command: UInt8, size: UInt8, _ arguments: [UInt8], transaction: UInt8?, echo: Int) throws -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        if isAsleep || (dropsAnswersToWrites && hasDropped) { throw NagaError.noAnswer }
        let a = arguments + Array(repeating: 0, count: 80 - arguments.count)
        let reply = try answer(cls, command, a, transaction: transaction ?? 0x1F)
        hasDropped = dropsAnswersToWrites && command & 0x80 == 0
        if hasDropped { throw NagaError.noAnswer }
        return reply + Array(repeating: 0, count: 80 - reply.count)
    }

    private func answer(_ cls: UInt8, _ command: UInt8, _ a: [UInt8], transaction: UInt8) throws -> [UInt8] {
        let unsupported = NagaError.unsupported(cls, command), rejected = NagaError.rejected(cls, command)
        let isV3 = model == .nagaV3Pro, p = Int(a[0]), key = UInt16(cls) << 8 | UInt16(command | 0x80), isWrite = command & 0x80 == 0
        func bank() throws -> Bank { if let b = banks[p], p < 2 || model.profileSlots > 1 { return b } else { throw rejected } }
        func perProfile(at first: Int = 1, count: Int = 1) throws -> [UInt8] {
            if isWrite { _ = try bank(); banks[p]!.values[key] = Array(a[first..<(first + count)]); return a }
            guard let v = try bank().values[key] else { throw unsupported }
            return Array(a[0..<first]) + v
        }
        switch (cls, command) {
        case (0, 0x82): return Array(serial.utf8)
        case (0, 0x81), (0, 0x87): return [1, 3]
        case (0, 0xB9): if isV3 { return [plate.rawValue] } else { throw unsupported }
        case (7, 0x80): return [0, battery]
        case (7, 0x84): if model.isRechargeable { return [0, 0] } else { throw unsupported }
        case (7, 0x01), (7, 0x81), (7, 0x03), (7, 0x83), (0, 0x05), (0, 0x85):
            if isWrite { shared[key] = Array(a[0..<2]) }
            return shared[key]!
        case (0, 0x0E), (0, 0x8E), (2, 0x30), (2, 0xB0), (0x15, 0x0B), (0x15, 0x8B): if isV3 { return try perProfile() } else { throw unsupported }
        case (2, 0x16), (2, 0x96): return try perProfile()
        case (2, 0x17), (2, 0x97): if isV3 { return try perProfile() } else { throw unsupported }
        case (4, 0x06), (4, 0x86): return try perProfile(count: 37)
        case (4, 0x05): return a
        case (0x0F, 0x82), (0x0F, 0x02):
            guard let zone = LightZone(rawValue: a[1]), model.lights.contains(zone) else { throw model.lights.isEmpty ? unsupported : rejected }
            let k = 0x8200 | UInt16(a[1])
            if isWrite { _ = try bank(); banks[p]!.values[k] = Array(a[2..<9]); return a }
            // The profile isn't repeated here, as on the real ones.
            return [0, a[1]] + (try bank().values[k]!)
        case (0x0F, 0x84), (0x0F, 0x04):
            if model.lights.isEmpty { throw unsupported }
            let zones = isWrite && a[1] == 0 ? model.lights : LightZone(rawValue: a[1]).map { [$0] } ?? []
            guard !zones.isEmpty, zones.allSatisfy(model.lights.contains) else { throw rejected }
            if isWrite { for z in zones { banks[p]!.values[0x8400 | UInt16(z.rawValue)] = [a[2]] }; return a }
            return [a[0], a[1]] + (try bank().values[0x8400 | UInt16(a[1])]!)
        case (2, 0x8C), (2, 0x0C):
            guard let button = MouseButton(id: a[1]), let layer = Layer(rawValue: a[2]), model.buttons.contains(button), model.layers.contains(layer) else { throw rejected }
            let slot = ButtonSlot(button, layer)
            guard isWrite else { return [a[0], a[1], a[2]] + (try bank().buttons[slot]!) }
            _ = try bank()
            let bytes = Array(a[3..<10])
            banks[p]!.buttons[slot] = bytes
            // The Naga V2 HyperSpeed only acts on a side button's write when it carries that button's own number.
            let wanted = button.sideNumber.flatMap { model.sideButtonTransactions?[$0] } ?? transaction
            if transaction == wanted, isV3 ? p == active : p == 0 { live[slot] = bytes }
            return a
        case (5, _):
            if model.profileSlots == 1 { throw rejected }
            switch command {
            case 0x81: return [5] + assigned.sorted().map(UInt8.init)
            case 0x84: return [UInt8(active)]
            case 0x02: if assigned.insert(p).inserted { return a } else { throw rejected }
            case 0x03: if p > 1, assigned.remove(p) != nil { return a } else { throw rejected }
            case 0x04:
                guard assigned.contains(p) else { throw rejected }
                active = p
                banks[0] = banks[p]
                live = banks[p]!.buttons
                return a
            default: throw unsupported
            }
        case (6, _):
            guard isV3 else { throw unsupported }
            let id = UInt16(a[0]) << 8 | UInt16(a[1]), at = macros.firstIndex { $0.id == id }
            switch command {
            case 0x8B:
                let page = macros.dropFirst(Int(id)).prefix(32)
                return [a[0], a[1], UInt8(macros.count >> 8), UInt8(macros.count & 0xFF)] + page.flatMap { [UInt8($0.id >> 8), UInt8($0.id & 0xFF)] }
            case 0x88: guard let at else { throw rejected }; return [a[0], a[1], 0, 0, 0, UInt8(macros[at].steps.count)]
            case 0x89: guard let at else { throw rejected }; return Array(a[0..<7]) + macros[at].steps
            case 0x08: macros.append((id, [])); return a
            case 0x09: guard let at else { throw rejected }; macros[at].steps = Array(a[7..<(7 + Int(a[6]))]); return a
            case 0x03: guard let at else { throw rejected }; macros.remove(at: at); return a
            default: throw unsupported
            }
        default: throw unsupported
        }
    }
}
#endif
