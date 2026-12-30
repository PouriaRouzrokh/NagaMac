import Foundation
import Testing
@testable import NagaCore

@Test func reportRoundTripAndChecksum() throws {
    let r = RazerReport(transaction: 5, commandClass: 2, command: 0x0C, size: 10, arguments: [1, 0x40, 0, 2, 2, 0, 4])
    #expect(r.bytes.count == 90)
    #expect(RazerReport(bytes: r.bytes) == r)
    var broken = r.bytes
    broken[12] ^= 1
    #expect(RazerReport(bytes: broken) == nil)
}

@Test func keyTableHasNoDuplicates() {
    #expect(Set(Key.all.map(\.usage)).count == Key.all.count)
    let codes = Key.all.compactMap(\.macCode)
    #expect(Set(codes).count == codes.count)
    #expect(Set(Key.all.map { $0.name(on: .windows) }).count == Key.all.count)
    #expect(Set(Key.all.map(\.name)).count == Key.all.count)
}

@Test func keysMatchTheirUSBCodes() {
    for (name, usage, mac) in [("A", 0x04, 0), ("Z", 0x1D, 6), ("1", 0x1E, 18), ("0", 0x27, 29), ("F1", 0x3A, 122),
                               ("F12", 0x45, 111), ("F13", 0x68, 105), ("F20", 0x6F, 90), ("Space", 0x2C, 49), ("↑", 0x52, 126)] {
        #expect(Key.named(name)?.usage == UInt8(usage))
        #expect(Key.named(name)?.macCode == mac)
    }
}

@Test func everyActionSurvivesEncoding() {
    var actions: [ButtonAction] = [.off, .doubleClick, .dpiUp, .dpiDown, .dpiCycle, .dpiStage(3), .sniper(400), .nextWheelMode, .nextWheelStage,
                                   .hypershift, .nextProfile, .profile(2), .other([9, 1, 2, 0, 0, 0, 0])]
    actions += MouseFunction.allCases.map(ButtonAction.mouse) + MediaKey.allCases.map(ButtonAction.media)
    for key in Key.all { for m: UInt8 in 0...15 { actions.append(.shortcut(Shortcut(Modifiers(rawValue: m), usage: key.usage))); actions.append(.doublePress(Shortcut(Modifiers(rawValue: m), usage: key.usage))) } }
    for m: UInt8 in 1...15 { let s = Shortcut(Modifiers(rawValue: m), usage: 0); actions += [.shortcut(s), .doublePress(s)] }
    for a in actions {
        #expect(a.bytes.count == 7)
        #expect(ButtonAction(bytes: a.bytes) == a)
    }
}

@Test func factoryBytesDecode() {
    #expect(ButtonAction(bytes: MouseButton(id: 0x4B)!.factoryBytes) == .shortcut(Shortcut([], "=")!))
    #expect(ButtonAction(bytes: MouseButton.ringFinger.factoryBytes) == .hypershift)
    #expect(ButtonAction(bytes: MouseButton.tiltLeft.factoryBytes) == .mouse(.scrollLeft))
    #expect(MouseModel.nagaV3Pro.buttons.count == 33 && MouseModel.nagaV2Pro.buttons.count == 30)
    #expect(MouseModel.nagaV2HyperSpeed.buttons.count == 21 && MouseModel.nagaPro.buttons.count == 30)
}

@Test func systemShortcutsFollowUserChanges() {
    let stored: [String: Any] = [
        "64": ["enabled": false],
        "32": ["enabled": true, "value": ["parameters": [65535, 101, 0x100000], "type": "standard"]],
    ]
    let r = ScannerResult(ShortcutScanner.resolve(stored: stored))
    #expect(r[64] == .some(nil))
    #expect(r[32] == Shortcut(.command, "F9"))
    #expect(r[33] == Shortcut(.control, "↓"))
    #expect(r[118] == .some(nil))
}
private func ScannerResult(_ l: [(id: Int, name: String, shortcut: Shortcut?)]) -> [Int: Shortcut?] {
    Dictionary(uniqueKeysWithValues: l.map { ($0.id, $0.shortcut) })
}

@Test func readsShortcutFormatsAppsUse() {
    func one(_ v: Any) -> Shortcut? { ShortcutScanner.shortcuts(in: ["x": v]).first?.1 }
    #expect(one(["keyCode": 126, "modifierFlags": 1_572_864]) == Shortcut([.option, .command], "↑"))
    #expect(one(#"{"carbonModifiers":2048,"carbonKeyCode":49}"#) == Shortcut(.option, "Space"))
    #expect(one(#"{"kind":"key","keyCode":14,"modifierFlagsRawValue":1048576}"#) == Shortcut(.command, "E"))
    #expect(one(#"{"kind":"modifierOnly","keyCode":55,"modifierFlagsRawValue":1048576}"#) == nil)
    #expect(one(Data(#"{"kind":"key","keyCode":14,"modifierFlagsRawValue":1048576}"#.utf8)) == Shortcut(.command, "E"))
    #expect(one(["keyCode": 65535, "modifiers": 0]) == nil)
    #expect(one(["other": 1]) == nil)
}

@Test func readsHammerspoonAndServices() {
    let lua = """
    hs.hotkey.bind({"cmd", "alt"}, "T", function() end)
    -- hs.hotkey.bind({"cmd"}, "Y", function() end)
    hs.hotkey.bind({}, "`", function() end)
    """
    #expect(ShortcutScanner.hammerspoon(lua).map(\.shortcut) == [Shortcut([.command, .option], "T")!, Shortcut([], "`")!])
    #expect(ShortcutScanner.keyEquivalent("@$e") == Shortcut([.command, .shift], "E"))
    #expect(ShortcutScanner.keyEquivalent("^$D") == Shortcut([.control, .shift], "D"))
}

@Test func freeShortcutSkipsTaken() throws {
    let index = ShortcutIndex(ShortcutScanner.common())
    let first = try #require(index.firstFree())
    let second = try #require(index.firstFree(excluding: [first]))
    #expect(first != second)
    #expect(index.uses(of: Shortcut(.command, "C")!).first?.action == "Copy")
}

@Test func dpiStageLimits() {
    #expect(DPIStages(values: [100, 50_000], active: 2).isValid(maxDPI: 50_000))
    #expect(!DPIStages(values: [50], active: 1).isValid(maxDPI: 50_000))
    #expect(!DPIStages(values: [800], active: 2).isValid(maxDPI: 50_000))
    #expect(!DPIStages(values: [], active: 1).isValid(maxDPI: 50_000))
}

@Test func doublePressSteps() {
    // 1 presses a key, 2 lets it go, 11 waits. E3 is left ⌘ and 06 is C.
    #expect(ButtonAction.doublePress(Shortcut(.command, usage: 0)).macro!.steps == [1, 0xE3, 0x11, 30, 2, 0xE3, 0x11, 70, 1, 0xE3, 0x11, 30, 2, 0xE3])
    #expect(ButtonAction.doublePress(Shortcut(.command, "C")!).macro!.steps == [1, 0xE3, 1, 6, 0x11, 30, 2, 6, 0x11, 70, 1, 6, 0x11, 30, 2, 6, 2, 0xE3])
    for m: UInt8 in 0...15 {
        let macro = ButtonAction.doublePress(Shortcut(Modifiers(rawValue: m), usage: 4)).macro!
        #expect(macro.steps.count <= 64)
        // Every key that goes down comes up again.
        var down: [UInt8] = []
        for i in stride(from: 0, to: macro.steps.count, by: 2) {
            if macro.steps[i] == 1 { down.append(macro.steps[i + 1]) }
            if macro.steps[i] == 2 { down.removeAll { $0 == macro.steps[i + 1] } }
        }
        #expect(down.isEmpty)
    }
    // A macro from Razer's own software isn't mistaken for a double press.
    #expect(ButtonAction(bytes: [3, 3, 0x1F, 0x70, 1, 0, 0]) == .other([3, 3, 0x1F, 0x70, 1, 0, 0]))
}

@Test func recognizesSingleAndDoublePresses() {
    let cmd = Shortcut(.command, usage: 0), cmdC = Shortcut(.command, "C")!
    var c = PressCapture()
    #expect(c.modifiers(.command, at: 0) == nil)
    #expect(c.modifiers([], at: 0.1) == .once(cmd))
    #expect(c.modifiers(.command, at: 0.3) == nil)
    #expect(c.modifiers([], at: 0.4) == .twice(cmd))
    // Too slow, so these are two single presses.
    #expect(c.modifiers(.command, at: 2) == nil)
    #expect(c.modifiers([], at: 2.1) == .once(cmd))
    #expect(c.modifiers(.command, at: 3) == nil)
    #expect(c.modifiers([], at: 3.1) == .once(cmd))
    // Letting go of ⌘ after ⌘C isn't a ⌘ press.
    c = PressCapture()
    #expect(c.modifiers(.command, at: 0) == nil)
    #expect(c.key(cmdC, at: 0.1) == .once(cmdC))
    #expect(c.key(cmdC, at: 0.3) == .twice(cmdC))
    #expect(c.modifiers([], at: 0.4) == nil)
    // Two modifiers pressed one after the other count together.
    #expect(c.modifiers(.command, at: 5) == nil)
    #expect(c.modifiers([.command, .shift], at: 5.1) == nil)
    #expect(c.modifiers(.shift, at: 5.2) == nil)
    #expect(c.modifiers([], at: 5.3) == .once(Shortcut([.command, .shift], usage: 0)))
}

@Test func windowsNamesAndConversion() {
    let s = Shortcut([.command, .shift], "2")!
    #expect(s.display(on: .windows) == "Shift+Win+2")
    #expect(s.converted(to: .windows).display(on: .windows) == "Ctrl+Shift+2")
    #expect(s.converted(to: .windows).converted(to: .mac) == s)
    #expect(Shortcut([], "Delete")!.display(on: .windows) == "Backspace")
    #expect(Shortcut([.control, .option], "Forward Delete")!.display(on: .windows) == "Ctrl+Alt+Delete")
    #expect(Shortcut(.control, usage: 0).display(on: .windows) == "Ctrl")
    #expect(!Key.all(on: .mac).contains { $0.macCode == nil })
}

@Test func windowsListIsSound() {
    let index = ShortcutIndex(WindowsShortcuts.uses)
    #expect(index.uses.count == WindowsShortcuts.uses.count)
    #expect(index.uses(of: Shortcut(.command, "L")!).first?.reach == .everywhere)
    #expect(WindowsShortcuts.features.count == 26)
}

@Test func stagesSortWithTheSameSpeedInUse() {
    #expect(DPIStages(values: [15_000, 3000, 9000], active: 1).sorted == DPIStages(values: [3000, 9000, 15_000], active: 3))
    #expect(DPIStages(values: [800, 800, 400], active: 2).sorted == DPIStages(values: [400, 800, 800], active: 3))
    #expect(DPIStages.factory.sorted == .factory && DPIStages.factory.isValid(maxDPI: 20_000))
    #expect(DPIStages(values: [50, 25_000], active: 2).limited(to: 20_000) == DPIStages(values: [100, 20_000], active: 2))
    #expect(MouseModel.nagaV3Pro.factoryLayout.count == 66 && MouseModel.nagaV2Pro.factoryLayout.count == 30)
}

@Test func keysCanBeEnteredOneAtATime() {
    let ctrl = Shortcut(.control, usage: 0), left = Shortcut([], "←")!, ctrlLeft = Shortcut(.control, "←")!
    var e = StepEntry()
    #expect(e.add(.once(ctrl)) == .once(ctrl))
    #expect(e.add(.once(Shortcut(.shift, usage: 0))) == .once(Shortcut([.control, .shift], usage: 0)))
    #expect(e.add(.once(left)) == .once(Shortcut([.control, .shift], "←")!))
    e = StepEntry()
    #expect(e.add(.once(ctrl)) == .once(ctrl))
    #expect(e.add(.once(left)) == .once(ctrlLeft))
    #expect(e.add(.twice(left)) == .twice(ctrlLeft))
    // Pressed together, or without a modifier first, nothing is added.
    e = StepEntry()
    #expect(e.add(.once(left)) == .once(left))
    #expect(e.add(.once(ctrl)) == .once(ctrl))
    #expect(e.add(.twice(ctrl)) == .twice(ctrl))
    #expect(e.add(.once(Shortcut(.command, "C")!)) == .once(Shortcut(.command, "C")!))
}

@Test func citrixInputModeIsRead() {
    #expect(Citrix.inputMode(in: "[WFClient]\nKeyboardInputMode=Automatic\nCTXIME=2") == "Automatic")
    #expect(Citrix.inputMode(in: "[WFClient]\r\nkeyboardinputmode = Scancode\r\n") == "Scancode")
    #expect(Citrix.inputMode(in: "[WFClient]\nKeyboardTimer=0") == "Automatic")
}

// MARK: Whole mice, simulated

@Test(arguments: MouseModel.all) func everySettingIsStoredAndReadBack(_ model: MouseModel) throws {
    let sim = SimulatedMouse(model), m = NagaMouse(sim)
    let info = try m.info()
    #expect(try m.serial() == "SIM0000001")
    #expect(info.battery == 82 && info.sleepSeconds == 300)
    #expect(info.plate == (model == .nagaV3Pro || model == .nagaV2HyperSpeed ? .twelve : nil))
    #expect(try m.settings(profile: 1) == {
        var s = model.factorySettings
        if model != .nagaV3Pro { s.smartReel = nil }
        return s
    }())
    #expect(try m.buttons(profile: 1) == model.factoryLayout)

    try m.setStages(DPIStages(values: [500, model.maxDPI], active: 2), profile: 1)
    #expect(throws: NagaError.self) { try m.setStages(DPIStages(values: [model.maxDPI + 50], active: 1), profile: 1) }
    for r in PollingRate.allCases { try m.setPolling(r, profile: 1); #expect(try m.settings(profile: 1).polling == r) }
    try m.setSleep(seconds: 600)
    try m.setLowBattery(percent: 20)
    for zone in model.lights { try m.setLight(.solid(RGB(red: 1, green: 2, blue: 3)), zone: zone, profile: 1) }
    if !model.lights.isEmpty { try m.setBrightness(60, profile: 1) }
    let after = try m.settings(profile: 1)
    #expect(after.brightness == (model.lights.isEmpty ? nil : 60) && after.lights.count == model.lights.count)

    // Every button does the new thing at once and reads back as set.
    for slot in model.factoryLayout.keys where !slot.button.isLocked {
        for action in [ButtonAction.shortcut(Shortcut([.command, .shift], "K")!), .mouse(.scrollLeft), .media(.mute)] {
            try m.setButton(slot, bytes: action.bytes, profile: 1)
            #expect(try ButtonAction(bytes: m.buttonBytes(slot, profile: 1)) == action)
            #expect(sim.live[slot].map(model.fromMouse) == action.bytes, "\(model.name(of: slot.button)) isn't live")
        }
    }
}

@Test(arguments: MouseModel.all) func profilesAreAddedAndRemoved(_ model: MouseModel) throws {
    let sim = SimulatedMouse(model), m = NagaMouse(sim)
    guard model.profileSlots > 1 else {
        #expect(try m.profiles() == [1] && m.activeProfile() == 1)
        #expect(throws: NagaError.self) { try m.createProfile(copying: 1) }
        return
    }
    let side = ButtonSlot(MouseButton(id: 0x42)!, .normal), copy = ButtonAction.shortcut(Shortcut(.command, "C")!).bytes
    try m.setButton(side, bytes: copy, profile: 1)
    let new = try m.createProfile(copying: 1)
    #expect(new == 2)
    #expect(try m.settings(profile: new) == m.settings(profile: 1) && m.buttons(profile: new) == m.buttons(profile: 1))
    // Changing the other profile leaves the one in use alone.
    try m.setButton(side, bytes: ButtonAction.off.bytes, profile: new)
    #expect(sim.live[side] == copy)
    try m.activate(profile: new)
    #expect(sim.live[side] == ButtonAction.off.bytes)
    while try m.profiles().count < 5 { _ = try m.createProfile(with: model.factorySettings, buttons: model.factoryLayout) }
    #expect(throws: NagaError.self) { try m.createProfile(copying: 1) }
    try m.deleteProfile(new)
    #expect(try m.activeProfile() == 1 && m.profiles() == [1, 3, 4, 5])
}

@Test func settingsMoveBetweenDifferentMice() throws {
    // What one mouse doesn't have is left out, and a speed it can't reach becomes its fastest.
    var s = MouseModel.nagaV3Pro.factorySettings
    s.stages = DPIStages(values: [400, 50_000], active: 2)
    let m = NagaMouse(SimulatedMouse(.nagaV2HyperSpeed))
    try m.apply(s, profile: 1)
    #expect(try m.stages(profile: 1).values == [400, 30_000])
    #expect(try m.settings(profile: 1).wheelMode == nil)
}

@Test func doublePressesAreStoredOnce() throws {
    let m = NagaMouse(SimulatedMouse(.nagaV3Pro)), twice = ButtonAction.doublePress(Shortcut(.command, usage: 0))
    for layer in Layer.allCases { try m.setButton(ButtonSlot(MouseButton(id: 0x40)!, layer), bytes: twice.bytes, profile: 1) }
    #expect(try m.macros() == [twice.macro!.id] && m.macro(twice.macro!.id) == twice.macro!.steps)
    for layer in Layer.allCases { try m.setButton(ButtonSlot(MouseButton(id: 0x40)!, layer), bytes: ButtonAction.off.bytes, profile: 1) }
    try m.removeUnusedMacros()
    #expect(try m.macros().isEmpty)
}

@Test func aSleepingMouseIsntMistakenForOneWithoutTheSetting() throws {
    let sim = SimulatedMouse(.nagaV2Pro), m = NagaMouse(sim)
    sim.isAsleep = true
    #expect(throws: NagaError.noAnswer) { try m.info() }
    sim.isAsleep = false
    #expect(try m.info().battery == 82)
}

@Test func modelsAreToldApart() {
    let ids = MouseModel.all.flatMap { [$0.cableID, $0.dongleID].compactMap { $0 } }
    #expect(Set(ids).count == ids.count && Set(MouseModel.all.map(\.id)).count == MouseModel.all.count)
    #expect(MouseModel.usb(0xE8) == .nagaV3Pro && MouseModel.usb(0xB4) == .nagaV2HyperSpeed && MouseModel.bluetooth(0xA9) == .nagaV2Pro)
    #expect(MouseModel.usb(0x9999) == nil)
    #expect(RazerDevices.isMouse(named: "Razer DeathAdder V3") && !RazerDevices.isMouse(named: "Razer BlackWidow V4") && !RazerDevices.isMouse(named: "Razer Mouse Dock Pro"))
    #expect(NagaMouse.serial("000000000000") == nil && NagaMouse.serial("PM2100H00000001") == "PM2100H00000001" && NagaMouse.serial("") == nil)
    // The top buttons sit behind the wheel on every model but the V3 Pro.
    #expect(MouseModel.nagaV3Pro.name(of: .dpiFront) == "Edge front" && MouseModel.nagaPro.name(of: .dpiFront) == "Top front")
}
