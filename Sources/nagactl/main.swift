import Foundation
import NagaCore

func hex(_ b: some Sequence<UInt8>) -> String { b.map { String(format: "%02X", $0) }.joined(separator: " ") }
if CommandLine.arguments.dropFirst().first == "shortcuts" {
    for u in ShortcutScanner.scan().sorted(by: { ($0.reach.rawValue, $0.owner, $0.action) < ($1.reach.rawValue, $1.owner, $1.action) }) where u.reach != .common {
        print(u.shortcut.display.padding(toLength: 16, withPad: " ", startingAt: 0), u.owner, "|", u.action)
    }
    for l in ShortcutScanner.modifierListeners() { print(l.modifier.symbols, "alone:", l.owner) }
    exit(0)
}
let ports = RazerDevices.find().ports
guard let port = ports.first else { print("No supported mouse is plugged in."); exit(1) }
if ports.count > 1 { print("Using the first of \(ports.count): \(port.model.name)") }
let mouse = try NagaConnection(port)

// nagactl raw <class> <command> <size> [arguments...], all in hex. Several commands can be separated by "/".
if CommandLine.arguments.dropFirst().first == "raw" {
    for part in CommandLine.arguments.dropFirst(2).split(separator: "/") {
        let b = part.compactMap { UInt8($0, radix: 16) }
        let shown = hex(b)
        do { print(shown, "=>", hex(try mouse.send(b[0], b[1], size: b[2], Array(b.dropFirst(3))).prefix(max(10, min(80, Int(b[2])))))) }
        catch { print(shown, "=>", error.localizedDescription) }
    }
    exit(0)
}
let naga = NagaMouse(mouse), model = mouse.model
do { _ = try naga.activeProfile() } catch { print(error.localizedDescription); exit(1) }

/// Writes every setting to a spare profile, reads it back, then removes the profile. Profile 1 is never written.
func selfTest() throws -> Int {
    var failures = 0
    func step(_ name: String, _ body: () throws -> Void) {
        do { try body(); print("  ok   \(name)") } catch { failures += 1; print("  FAIL \(name): \(error.localizedDescription)") }
    }
    let infoBefore = try naga.info(), activeBefore = try naga.activeProfile(), listBefore = try naga.profiles()
    let before = (try naga.settings(profile: 1), try naga.buttons(profile: 1))
    let p = try naga.createProfile(copying: 1)
    print("spare profile \(p)")
    step("new profile copies settings and buttons") {
        guard try naga.settings(profile: p) == before.0, try naga.buttons(profile: p) == before.1 else { throw NagaError.verifyFailed("Copy") }
    }
    for s in [DPIStages(values: [100, 1234, 50_000], active: 2).limited(to: model.maxDPI), DPIStages(values: [800], active: 1), .factory] {
        step("DPI stages \(s.values) active \(s.active)") { try naga.setStages(s, profile: p) }
    }
    for r in PollingRate.allCases { step("polling \(r.hertz)") { try naga.setPolling(r, profile: p) } }
    if model.hasWheelModes {
        for m in WheelMode.allCases { step("wheel \(m.name)") { try naga.setWheelMode(m, profile: p) } }
        step("wheel cycle") { try naga.setWheelCycle([.tactile, .precision], profile: p) }
        step("skipped wheel mode is allowed again") {
            try naga.setWheelMode(.freeSpin, profile: p)
            guard try naga.wheelCycle(profile: p) == Set(WheelMode.allCases) else { throw NagaError.verifyFailed("Wheel cycle") }
        }
    }
    for on in [true, false] {
        if before.0.scrollAcceleration != nil { step("scroll acceleration \(on)") { try naga.setScrollAcceleration(on, profile: p) } }
        if before.0.smartReel != nil { step("smart reel \(on)") { try naga.setSmartReel(on, profile: p) } }
    }
    for b in [0, 50, 100] where before.0.brightness != nil { step("brightness \(b)") { try naga.setBrightness(b, profile: p) } }
    let c = RGB(red: 20, green: 200, blue: 90)
    for z in model.lights where before.0.lights[z] != nil {
        for e in [LightEffect.solid(c), .breathing(c), .wave, .spectrum, .off] { step("\(z.name) \(e)") { try naga.setLight(e, zone: z, profile: p) } }
    }
    let shortcut = ButtonAction.shortcut(Shortcut([.command, .option], "K")!)
    for b in model.buttons where !b.isLocked {
        for l in model.layers { step("\(model.name(of: b)) \(l) shortcut") { try naga.setButton(ButtonSlot(b, l), bytes: shortcut.bytes, profile: p) } }
    }
    let k = ButtonSlot(MouseButton(id: 0x40)!, .normal)
    let actions: [ButtonAction] = [.off, .doubleClick, .dpiUp, .dpiDown, .dpiCycle, .dpiStage(2), .sniper(400), .nextProfile, .profile(1)]
        + (model.hasWheelModes ? [.nextWheelMode] : []) + (model.hasHypershift ? [.hypershift] : []) + MouseFunction.allCases.map(ButtonAction.mouse) + MediaKey.allCases.map(ButtonAction.media)
    for a in actions { step("action \(a.name)") { try naga.setButton(k, bytes: a.bytes, profile: p) } }
    if model.hasDoublePress { try naga.removeUnusedMacros() }
    let macrosBefore = model.hasDoublePress ? try naga.macros() : []
    if model.hasDoublePress {
        let doubles = [Shortcut(.command, usage: 0), Shortcut(.control, usage: 0), Shortcut([.command, .shift], usage: 0), Shortcut([], "Space")!,
                       Shortcut(.command, "C")!, Shortcut(.all, "F20")!].map(ButtonAction.doublePress)
        for a in doubles {
            step("action \(a.name)") {
                try naga.setButton(k, bytes: a.bytes, profile: p)
                guard try naga.macro(a.macro!.id) == a.macro!.steps else { throw NagaError.verifyFailed("Double press") }
            }
        }
        step("the same double press is stored once") {
            let count = try naga.macros().count
            try naga.setButton(ButtonSlot(k.button, .hypershift), bytes: doubles[0].bytes, profile: p)
            guard try naga.macros().count == count else { throw NagaError.verifyFailed("Double press") }
        }
        // Puts something else on the button, so only the other layer still uses a double press.
        step("modifier on its own") { try naga.setButton(k, bytes: ButtonAction.shortcut(Shortcut(.option, usage: 0)).bytes, profile: p) }
        step("unused double presses are cleared, used ones stay") {
            try naga.removeUnusedMacros()
            guard Set(try naga.macros()) == Set(macrosBefore + [doubles[0].macro!.id]) else { throw NagaError.verifyFailed("Double press") }
        }
    }
    if model.hasWheelModes {
        step("rapid wheel changes on the active profile") {
            try naga.activate(profile: p)
            defer { try? naga.activate(profile: activeBefore) }
            for m: WheelMode in [.tactile, .freeSpin, .precision, .tactile, .precision, .freeSpin, .tactile, .freeSpin, .precision] {
                let start = Date()
                try naga.setWheelMode(m, profile: p)
                usleep(400_000)
                guard try naga.wheelMode(profile: p) == m else { throw NagaError.verifyFailed("\(m.name) didn't last") }
                print("       \(m.name) \(Int((Date().timeIntervalSince(start) - 0.4) * 1000)) ms")
            }
            for m: WheelMode in [.freeSpin, .tactile, .freeSpin, .precision] { try naga.setWheelMode(m, profile: p) }
            usleep(600_000)
            guard try naga.wheelMode(profile: p) == .precision else { throw NagaError.verifyFailed("Last change") }
        }
        step("quick profile switches keep each wheel mode") {
            let home = try naga.wheelMode(profile: activeBefore)
            try naga.activate(profile: p)
            for m in WheelMode.allCases where m != home {
                try naga.setWheelMode(m, profile: p)
                try naga.activate(profile: activeBefore)
                try naga.activate(profile: p)
                try naga.activate(profile: activeBefore)
                guard try naga.wheelMode(profile: p) == m, try naga.wheelMode(profile: activeBefore) == home else { throw NagaError.verifyFailed("Wheel mode") }
                try naga.activate(profile: p)
            }
            try naga.activate(profile: activeBefore)
        }
    }
    if let seconds = infoBefore.sleepSeconds { step("sleep time") { try naga.setSleep(seconds: 600); try naga.setSleep(seconds: seconds) } }
    if let percent = infoBefore.lowBatteryPercent { step("low battery") { try naga.setLowBattery(percent: 20); try naga.setLowBattery(percent: percent) } }
    step("remove spare profile") { try naga.deleteProfile(p) }
    step("everything else unchanged") {
        guard try naga.settings(profile: 1) == before.0, try naga.buttons(profile: 1) == before.1, try naga.profiles() == listBefore,
              try naga.activeProfile() == activeBefore, try naga.info().sleepSeconds == infoBefore.sleepSeconds,
              try naga.info().lowBatteryPercent == infoBefore.lowBatteryPercent, try !model.hasDoublePress || naga.macros() == macrosBefore else { throw NagaError.verifyFailed("Original state") }
    }
    return failures
}

if CommandLine.arguments.dropFirst().first == "selftest" {
    guard model.profileSlots > 1 else { print("The \(model.name) has no spare profile to test on."); exit(1) }
    let failures = try selfTest()
    print(failures == 0 ? "All checks passed." : "\(failures) failed.")
    exit(failures == 0 ? 0 : 1)
}

let info = try naga.info()
print("\(model.name), \(info.isWireless ? "dongle" : "cable"), firmware \(info.firmware), \(info.plate?.name ?? "side plate unknown"), battery \(info.battery.map(String.init) ?? "?")%\(info.charging ? " charging" : "")")
print("Profiles \(try naga.profiles()), active \(try naga.activeProfile())")
let active = try naga.activeProfile()
print(try naga.settings(profile: active))
let map = try naga.buttons(profile: active)
for b in model.buttons {
    print(model.name(of: b).padding(toLength: 18, withPad: " ", startingAt: 0), model.layers.map { map[ButtonSlot(b, $0)].map { ButtonAction(bytes: $0).name } ?? "-" }.joined(separator: "  |  "))
}
