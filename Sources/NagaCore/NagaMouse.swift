import Foundation

/// The mouse's settings as typed values. Every write is read back and compared. Use it from one queue at a time.
public final class NagaMouse: @unchecked Sendable {
    public let link: MouseLink
    public var model: MouseModel { link.model }

    /// Settings this mouse has turned out to have or not, by class and command.
    private var known: [UInt16: Bool] = [:]

    public init(_ link: MouseLink) { self.link = link }

    // MARK: Device

    /// Tells two mice of the same model apart. Nil when the mouse has no usable number.
    public func serial() throws -> String? {
        guard let r = try ask(0x00, 0x82, size: 0x16) else { return nil }
        return Self.serial(String(decoding: r.prefix(22).prefix { $0 != 0 }, as: UTF8.self))
    }

    /// Nil for text that isn't a real serial number, such as a row of zeros.
    public static func serial(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.count >= 6 && t.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } && Set(t).count > 1 ? t : nil
    }

    public func info() throws -> DeviceInfo {
        // The older mice answer the usual firmware question, the Naga V3 Pro a newer one.
        let firmware = try link.send(0x00, model.isTested ? 0x87 : 0x81, size: 4)
        return DeviceInfo(
            firmware: firmware.prefix(2).map(String.init).joined(separator: "."),
            plate: try plate(),
            battery: try ask(0x07, 0x80, size: 2).map { percent($0[1]) },
            charging: try ask(0x07, 0x84, size: 2)?[1] == 1,
            sleepSeconds: try ask(0x07, 0x83, size: 2).map { word($0, 0) },
            lowBatteryPercent: try ask(0x07, 0x81, size: 1).map { percent($0[0]) },
            isWireless: link.isWireless)
    }

    /// Nil when the mouse can't tell which side plate is on it.
    public func plate() throws -> SidePlate? {
        if model.hasFixedPlate { return model.plates[0] }
        guard let raw = try ask(0x00, 0xB9, size: 1)?[0], let plate = SidePlate(rawValue: raw) else { return model.isTested ? SidePlate.none : nil }
        return plate == .none && !model.isTested ? nil : plate
    }

    public func setSleep(seconds: Int) throws {
        let s = min(max(seconds, 60), 900)
        try link.send(0x07, 0x03, size: 2, split(s))
        try check(word(try link.send(0x07, 0x83, size: 2), 0) == s, "Sleep time")
    }

    public func setLowBattery(percent: Int) throws {
        let level = UInt8((Double(min(max(percent, 5), 50)) * 255 / 100).rounded())
        try link.send(0x07, 0x01, size: 1, [level])
        try check(try link.send(0x07, 0x81, size: 1)[0] == level, "Low battery level")
    }

    // MARK: Profiles

    public func profiles() throws -> [Int] {
        guard model.profileSlots > 1 else { return [1] }
        let reply = try link.send(0x05, 0x81, size: 0x50)
        return reply[1...model.profileSlots].filter { $0 != 0 && $0 <= model.profileSlots }.map(Int.init).sorted()
    }

    public func activeProfile() throws -> Int { model.profileSlots > 1 ? Int(try link.send(0x05, 0x84, size: 1)[0]) : 1 }

    public func activate(profile: Int) throws {
        guard model.profileSlots > 1 else { return }
        try link.send(0x05, 0x04, size: 1, [UInt8(profile)])
        try check(try activeProfile() == profile, "Profile")
        // The wheel changes over to this profile's mode. Switching again before it's done makes the mouse store the wrong mode.
        usleep(200_000)
    }

    /// Adds a profile that starts as a copy of `source`.
    public func createProfile(copying source: Int) throws -> Int {
        try createProfile(with: try settings(profile: source), buttons: try buttons(profile: source))
    }

    public func createProfile(with settings: ProfileSettings, buttons: [ButtonSlot: [UInt8]]) throws -> Int {
        let used = try profiles()
        guard model.profileSlots > 1, let slot = (1...model.profileSlots).first(where: { !used.contains($0) }) else {
            throw NagaError.verifyFailed("New profile")
        }
        try link.send(0x05, 0x02, size: 1, [UInt8(slot)])
        do {
            try check(try profiles().contains(slot), "New profile")
            try apply(settings, profile: slot)
            for (target, bytes) in buttons { try setButton(target, bytes: bytes, profile: slot) }
        } catch {
            _ = try? link.send(0x05, 0x03, size: 1, [UInt8(slot)])
            throw error
        }
        return slot
    }

    public func deleteProfile(_ profile: Int) throws {
        precondition(profile != 1, "Profile 1 always exists")
        if try activeProfile() == profile { try activate(profile: 1) }
        try link.send(0x05, 0x03, size: 1, [UInt8(profile)])
        try check(try !profiles().contains(profile), "Profile removal")
        if model.hasDoublePress, try !macros().isEmpty { try removeUnusedMacros() }
    }

    // MARK: Buttons

    public func buttonBytes(_ target: ButtonSlot, profile: Int) throws -> [UInt8] {
        // Mice that always use the same transaction number could give the last button's answer, so check which button it's for.
        let r = try link.send(0x02, 0x8C, size: 10, [UInt8(profile), target.button.id, target.layer.rawValue], transaction: nil, echo: 2)
        return model.fromMouse(Array(r[3..<10]))
    }

    /// Every button the mouse answers for.
    public func buttons(profile: Int) throws -> [ButtonSlot: [UInt8]] {
        var result: [ButtonSlot: [UInt8]] = [:]
        for button in model.buttons {
            for layer in model.layers {
                let target = ButtonSlot(button, layer)
                do { result[target] = try buttonBytes(target, profile: profile) }
                catch let e as NagaError where e.isRefusal && !model.isTested { continue }
            }
        }
        return result
    }

    public func setButton(_ target: ButtonSlot, bytes: [UInt8], profile: Int) throws {
        if let macro = ButtonAction(bytes: bytes).macro { try store(macro.steps, macro: macro.id) }
        if try buttonBytes(target, profile: profile) == bytes { return }
        let transaction = target.button.sideNumber.flatMap { model.sideButtonTransactions?[$0] }
        func write(to p: Int) throws {
            _ = try link.send(0x02, 0x0C, size: 10, [UInt8(p), target.button.id, target.layer.rawValue] + model.toMouse(bytes), transaction: transaction, echo: 0)
        }
        try write(to: profile)
        // The older mice act on a separate copy of the profile in use, numbered 0.
        if !model.isTested, try activeProfile() == profile { try write(to: 0) }
        try check(try buttonBytes(target, profile: profile) == bytes, model.name(of: target.button))
    }

    // MARK: Macros

    public func macros() throws -> [UInt16] {
        var ids: [UInt16] = []
        while true {
            let r = try link.send(0x06, 0x8B, size: 0x44, split(ids.count))
            // The reply repeats the start position, then gives the total and up to 32 numbers.
            let total = word(r, 2), page = min(total - ids.count, 32)
            guard page > 0 else { return ids }
            ids += (0..<page).map { UInt16(word(r, 4 + $0 * 2)) }
        }
    }

    public func macro(_ id: UInt16) throws -> [UInt8]? {
        guard try macros().contains(id) else { return nil }
        let r = try link.send(0x06, 0x88, size: 6, split(Int(id)))
        let size = word(r, 4)
        guard size <= 64 else { return nil }
        return Array(try link.send(0x06, 0x89, size: 0x47, split(Int(id)) + [0, 0, 0, 0, UInt8(size)])[7..<(7 + size)])
    }

    /// Macros are shared by all profiles, so one that's already there is used again.
    private func store(_ steps: [UInt8], macro id: UInt16) throws {
        precondition(steps.count <= 64)
        if try macro(id) == steps { return }
        // The mouse holds 100. Make room by dropping double presses no button uses any more.
        if try macros().count >= 100 { try removeUnusedMacros() }
        if try macros().contains(id) { try link.send(0x06, 0x03, size: 2, split(Int(id))) }
        try link.send(0x06, 0x08, size: 6, split(Int(id)) + [0, 0] + split(steps.count))
        try link.send(0x06, 0x09, size: UInt8(7 + steps.count), split(Int(id)) + [0, 0, 0, 0, UInt8(steps.count)] + steps)
        try check(try macro(id) == steps, "Double press")
    }

    /// Only touches this app's own macros, numbered 4000 to 4FFF.
    public func removeUnusedMacros() throws {
        let used = Set(try profiles().flatMap { try buttons(profile: $0).values }.compactMap { ButtonAction(bytes: $0).macro?.id })
        for id in try macros() where id >> 12 == 4 && !used.contains(id) { try link.send(0x06, 0x03, size: 2, split(Int(id))) }
    }

    // MARK: Profile settings

    public func settings(profile: Int) throws -> ProfileSettings {
        let p = UInt8(profile)
        var lights: [LightZone: LightEffect] = [:]
        for zone in model.lights {
            // The zones share one command, so each is looked up separately.
            guard let r = try ask(0x0F, 0x82, size: 12, [p, zone.rawValue], key: UInt16(zone.rawValue)) else { continue }
            lights[zone] = LightEffect(reply: r) ?? .off
        }
        let zone = model.lights.contains(.logo) ? LightZone.logo : model.lights.first
        return ProfileSettings(
            stages: try stages(profile: profile),
            polling: try polling(profile: profile),
            wheelMode: model.hasWheelModes ? try wheelMode(profile: profile) : nil,
            wheelCycle: model.hasWheelModes ? try wheelCycle(profile: profile) : nil,
            scrollAcceleration: try ask(0x02, 0x96, size: 2, [p]).map { $0[1] == 1 },
            smartReel: try ask(0x02, 0x97, size: model.isTested ? 0x50 : 2, [p]).map { $0[1] == 1 },
            brightness: try zone.flatMap { try ask(0x0F, 0x84, size: 3, [p, $0.rawValue]) }.map { percent($0[2]) },
            lights: lights)
    }

    /// Stores the settings this mouse has and leaves out the rest.
    public func apply(_ s: ProfileSettings, profile: Int) throws {
        let now = try settings(profile: profile)
        try setStages(s.stages.limited(to: model.maxDPI), profile: profile)
        try setPolling(s.polling, profile: profile)
        if let cycle = s.wheelCycle, now.wheelCycle != nil { try setWheelCycle(cycle, profile: profile) }
        if let mode = s.wheelMode, now.wheelMode != nil { try setWheelMode(mode, profile: profile) }
        if let on = s.scrollAcceleration, now.scrollAcceleration != nil { try setScrollAcceleration(on, profile: profile) }
        if let on = s.smartReel, now.smartReel != nil { try setSmartReel(on, profile: profile) }
        if let level = s.brightness, now.brightness != nil { try setBrightness(level, profile: profile) }
        for (zone, effect) in s.lights where now.lights[zone] != nil { try setLight(effect, zone: zone, profile: profile) }
    }

    public func stages(profile: Int) throws -> DPIStages {
        let r = try link.send(0x04, 0x86, size: model.isTested ? 0x50 : 0x26, [UInt8(profile)])
        let count = min(Int(r[2]), DPIStages.maxCount)
        let values = (0..<count).map { word(r, 4 + $0 * 7) }
        return DPIStages(values: values, active: min(max(Int(r[1]), 1), max(count, 1)))
    }

    public func setStages(_ s: DPIStages, profile: Int) throws {
        guard s.isValid(maxDPI: model.maxDPI) else { throw NagaError.rejected(0x04, 0x06) }
        var args: [UInt8] = [UInt8(profile), UInt8(s.active), UInt8(s.values.count)]
        for (i, dpi) in s.values.enumerated() { args += [UInt8(i + 1)] + split(dpi) + split(dpi) + [0, 0] }
        try link.send(0x04, 0x06, size: model.isTested ? UInt8(args.count) : 0x26, args)
        if !model.isTested {
            // The speed in use is a separate value on the older mice.
            let dpi = split(s.values[s.active - 1])
            try link.send(0x04, 0x05, size: 7, [UInt8(profile)] + dpi + dpi + [0, 0])
        }
        try check(try stages(profile: profile) == s, "DPI stages")
    }

    /// The Naga V3 Pro keeps a polling rate in each profile. The others have one for the whole mouse.
    private func polling(profile: Int) throws -> PollingRate {
        let raw = model.isTested ? try link.send(0x00, 0x8E, size: 2, [UInt8(profile)])[1] : try link.send(0x00, 0x85, size: 1)[0]
        return PollingRate(rawValue: raw) ?? .hz1000
    }

    public func setPolling(_ rate: PollingRate, profile: Int) throws {
        if model.isTested { return try set(0x00, 0x0E, 0x8E, profile, rate.rawValue, "Polling rate") }
        try link.send(0x00, 0x05, size: 1, [rate.rawValue])
        try check(try link.send(0x00, 0x85, size: 1)[0] == rate.rawValue, "Polling rate")
    }

    public func wheelMode(profile: Int) throws -> WheelMode {
        WheelMode(rawValue: try link.send(0x02, 0xB0, size: 2, [UInt8(profile)])[1]) ?? .tactile
    }

    public func setWheelMode(_ mode: WheelMode, profile: Int) throws {
        // The mouse won't stay in a mode the scroll mode button is set to skip.
        var cycle = try wheelCycle(profile: profile)
        if cycle.insert(mode).inserted { try setWheelCycle(cycle, profile: profile) }
        // The wheel changes over physically. A change sent while it's still moving is dropped, so send it again.
        for _ in 0..<8 {
            try link.send(0x02, 0x30, size: 2, [UInt8(profile), mode.rawValue])
            for _ in 0..<5 {
                if try wheelMode(profile: profile) == mode { return }
                usleep(50_000)
            }
        }
        throw NagaError.verifyFailed("Wheel mode")
    }

    public func wheelCycle(profile: Int) throws -> Set<WheelMode> {
        let bits = try link.send(0x15, 0x8B, size: 2, [UInt8(profile)])[1]
        return Set(WheelMode.allCases.filter { bits & $0.bit != 0 })
    }

    public func setWheelCycle(_ modes: Set<WheelMode>, profile: Int) throws {
        try set(0x15, 0x0B, 0x8B, profile, modes.reduce(0) { $0 | $1.bit }, "Scroll mode button")
    }

    public func setScrollAcceleration(_ on: Bool, profile: Int) throws {
        try set(0x02, 0x16, 0x96, profile, on ? 1 : 0, "Scroll acceleration")
    }

    public func setSmartReel(_ on: Bool, profile: Int) throws {
        try set(0x02, 0x17, 0x97, profile, on ? 1 : 0, "Smart Reel", size: model.isTested ? 0x50 : 2)
    }

    public func setBrightness(_ percent: Int, profile: Int) throws {
        let level = UInt8((Double(min(max(percent, 0), 100)) * 255 / 100).rounded())
        // The Naga V3 Pro takes zone 0 for all of them. The others get each zone they have.
        for zone in model.isTested ? [0] : model.lights.filter({ known[UInt16($0.rawValue)] != false }).map(\.rawValue) {
            try link.send(0x0F, 0x04, size: 3, [UInt8(profile), zone, level])
        }
        guard let zone = model.lights.contains(.logo) ? LightZone.logo : model.lights.first else { return }
        try check(try link.send(0x0F, 0x84, size: 3, [UInt8(profile), zone.rawValue])[2] == level, "Brightness")
    }

    public func setLight(_ effect: LightEffect, zone: LightZone, profile: Int) throws {
        let args = [UInt8(profile), zone.rawValue] + effect.payload
        try link.send(0x0F, 0x02, size: UInt8(args.count), args)
        let back = LightEffect(reply: try link.send(0x0F, 0x82, size: 12, [UInt8(profile), zone.rawValue]))
        try check(back == effect, "\(zone.name) light")
    }

    // MARK: Helpers

    /// Reads something only some mice have. Nil once the mouse has said it doesn't.
    private func ask(_ cls: UInt8, _ command: UInt8, size: UInt8, _ arguments: [UInt8] = [], key: UInt16? = nil) throws -> [UInt8]? {
        let key = key ?? UInt16(cls) << 8 | UInt16(command)
        if known[key] == false { return nil }
        do {
            let reply = try link.send(cls, command, size: size, arguments)
            known[key] = true
            return reply
        } catch let e as NagaError where e.isRefusal && known[key] == nil && !model.isTested {
            known[key] = false
            return nil
        }
    }

    private func set(_ cls: UInt8, _ write: UInt8, _ read: UInt8, _ profile: Int, _ value: UInt8, _ what: String,
                     size: UInt8 = 2) throws {
        try link.send(cls, write, size: size, [UInt8(profile), value])
        try check(try link.send(cls, read, size: size, [UInt8(profile)])[1] == value, what)
    }

    private func check(_ ok: Bool, _ what: String) throws { if !ok { throw NagaError.verifyFailed(what) } }
    private func word(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }
    private func split(_ v: Int) -> [UInt8] { [UInt8(v >> 8), UInt8(v & 0xFF)] }
    private func percent(_ b: UInt8) -> Int { Int((Double(b) * 100 / 255).rounded()) }
}
