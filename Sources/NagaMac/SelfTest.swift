#if DEBUG
import AppKit
import Carbon
import NagaCore

/// "-selftest" drives the same code the window uses, on a spare profile, then puts everything back.
@MainActor enum SelfTest {
    static func run(_ app: AppModel) async {
        var failures = 0
        func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }
        func check(_ name: String, _ ok: Bool) { if !ok { failures += 1 }; log((ok ? "  ok   " : "  FAIL ") + name) }
        func settle() async { try? await Task.sleep(for: .milliseconds(400)); while app.mouse?.status == .saving { try? await Task.sleep(for: .milliseconds(50)) } }

        guard var m = app.mouse, m.phase == .ready else { log("No mouse is ready."); exit(1) }
        let model = m.model
        if m.plate == nil { m.record.plate = .twelve }
        log(model.name)
        guard model.profileSlots > 1 else { log("  This model has no spare profile to test on. The unit tests cover it."); exit(0) }
        let home = m.active, before = (m.settings, m.buttons, m.profiles, m.record.macActions, m.record.appRules, m.speed)

        await m.addProfile(for: .windows)
        let spare = m.active
        check("add profile copies and switches to it", spare != home && m.buttons == before.1 && m.settings == before.0)
        guard spare != home else { exit(1) }

        let side = ButtonSlot(MouseButton(id: 0x40)!, .normal), other = ButtonSlot(MouseButton(id: 0x41)!, .normal)
        let hyper = ButtonSlot(MouseButton(id: 0x40)!, .hypershift), ai = ButtonSlot(model.hasHypershift ? .aiPrompt : .tiltLeft, .normal)
        let k = Shortcut([.command, .option], "K")!
        await m.assign(.device(.shortcut(k)), to: side)
        if model.hasHypershift { await m.assign(.device(.media(.mute)), to: hyper) }
        await m.assign(.device(.shortcut(k)), to: other)
        await m.refresh()
        check("shortcut stored", m.assignment(side) == .device(.shortcut(k)))
        if model.hasHypershift { check("Hypershift layer is separate", m.assignment(hyper) == .device(.media(.mute))) }
        check("duplicate button is reported", m.buttons(doing: .shortcut(k), except: side) == [other.button])
        await m.assign(.device(.off), to: ButtonSlot(.left, .normal))
        check("left click is protected", m.assignment(ButtonSlot(.left, .normal)) == .device(.mouse(.left)))

        await m.assign(.mac(.openApp(path: "/System/Applications/Calculator.app")), to: ai)
        await m.refresh()
        check("Mac action stored", m.assignment(ai) == .mac(.openApp(path: "/System/Applications/Calculator.app")))
        if case .shortcut(let relay) = ButtonAction(bytes: m.buttons[ai]!) {
            check("hidden shortcut is F13–F20", (0x68...0x6F).contains(relay.usage))
            // Delivers the hotkey event macOS would send, without opening anything.
            app.isRehearsing = true
            check("hidden shortcut reaches the app", HotkeyCenter.shared.simulate(relay) && app.lastFired == relay)
            app.isRehearsing = false
        } else { check("hidden shortcut", false) }

        // Double presses, and what a Windows profile does with Mac shortcuts.
        let twice = model.hasDoublePress ? ButtonAction.doublePress(Shortcut(.command, usage: 0)) : .shortcut(Shortcut(.command, "T")!)
        await m.assign(.device(twice), to: side)
        await m.refresh()
        check("a second ⌘ shortcut stored", m.assignment(side) == .device(twice) && m.title(m.assignment(side)) == (model.hasDoublePress ? "Win twice" : "Win+T"))
        await m.assign(.device(.shortcut(Shortcut([.command, .shift], "2")!)), to: other)
        check("Mac shortcuts are pointed out on a Windows profile", Set(m.mismatched).isSuperset(of: [side, other, ai]))
        await m.convertToWindows(m.mismatched)
        check("⌘ becomes Ctrl", m.title(m.assignment(other)) == "Ctrl+Shift+2" && m.title(m.assignment(side)) == (model.hasDoublePress ? "Ctrl twice" : "Ctrl+T"))
        check("Windows shortcuts are checked", m.conflictIndex.uses(of: Shortcut(.command, "L")!).first?.action == "Lock the computer")
        check("Mac shortcuts aren't checked for a Windows computer", !m.conflictIndex.uses.contains { $0.owner == "macOS" })
        m.setRule(app: "com.example.remote", profile: spare)
        check("they are once an app here uses the profile", m.conflictIndex.uses.contains { $0.owner == "macOS" })
        m.setRule(app: "com.example.remote", profile: nil)
        await m.assign(.device(.shortcut(Shortcut(.option, "Q")!)), to: ButtonSlot(MouseButton(id: 0x42)!, .normal))
        check("Alt buttons are found, ⌘⌥ ones aren't", m.sendsPlainAlt(m.assignment(ButtonSlot(MouseButton(id: 0x42)!, .normal))) && !m.sendsPlainAlt(m.assignment(other)))
        m.setRule(app: Citrix.viewerID, profile: spare)
        await settle()
        await UITest.shot("citrix")
        m.setRule(app: Citrix.viewerID, profile: before.4[Citrix.viewerID])
        await UITest.run(app, m, spare: spare, check: check, settle: settle)

        await m.resetButton(side)
        check("reset button", m.isFactory(side))

        m.change(\.stages, to: DPIStages(values: [450, 1700], active: 2)) { try $0.setStages($1, profile: $2) }
        if model.hasWheelModes {
            m.change(\.wheelCycle, to: [.tactile, .precision]) { if let c = $1 { try $0.setWheelCycle(c, profile: $2) } }
            m.setWheelMode(.freeSpin)
        }
        m.change(\.lights[.logo], to: .solid(RGB(red: 1, green: 2, blue: 250))) { if let e = $1 { try $0.setLight(e, zone: .logo, profile: $2) } }
        await settle()
        await m.refresh()
        check("choosing a skipped wheel mode brings it back", !model.hasWheelModes || m.settings?.wheelCycle == Set(WheelMode.allCases))
        check("settings stored", m.settings?.stages == DPIStages(values: [450, 1700], active: 2) && (!model.hasWheelModes || m.settings?.wheelMode == .freeSpin)
            && m.settings?.lights[.logo] == .solid(RGB(red: 1, green: 2, blue: 250)))
        m.change(\.stages, to: DPIStages(values: [1], active: 1)) { try $0.setStages($1, profile: $2) }
        for _ in 0..<40 where m.settings?.stages.values == [1] || m.status == .saving { try? await Task.sleep(for: .milliseconds(100)) }
        if case .failed = m.status { check("bad value is refused and undone", m.settings?.stages.values == [450, 1700]) } else { check("bad value is refused", false) }

        await m.select(home)
        m.setRule(app: "com.example.test", profile: spare)
        await app.appCameForward("com.example.test")
        check("app rule switches profile", m.active == spare)
        await app.appCameForward("com.example.unlisted")
        check("other apps return to the chosen profile", m.active == home)
        await app.appCameForward("com.example.test")
        await app.reconnect()
        guard let again = app.mouse, again.id == m.id else { log("  FAIL the mouse came back"); exit(1) }
        m = again
        await app.appCameForward("com.example.unlisted")
        check("reconnecting inside the app doesn't change what it returns to", m.active == home)
        await m.pressProfileButton(spare)
        await app.appCameForward("com.example.unlisted")
        await m.refresh()
        check("a profile picked on the mouse is left alone", m.active == spare)
        await app.appCameForward("com.example.test")
        await m.pressProfileButton(home)
        await app.appCameForward("com.example.test")
        check("the rule applies after the mouse's button was used", m.active == spare)
        await app.appCameForward("com.example.unlisted")
        check("and is undone again", m.active == home)
        let first = Task { await app.appCameForward("com.example.test") }
        await Task.yield()
        await app.appCameForward("com.example.unlisted")
        await app.appCameForward("com.example.test")
        await first.value
        await settle()
        check("quick app changes end on the last app's profile", m.active == spare)
        m.setRule(app: "com.example.test", profile: nil)
        await app.appCameForward("com.example.unlisted")
        check("turning the rule off returns to the chosen profile", m.active == home)
        await app.appCameForward("com.example.test")
        check("an app without a rule doesn't switch", m.active == home)
        m.setRule(app: "com.example.test", profile: spare)

        m.speed = PointerSpeed(ownScrollSpeed: true, scrollSpeed: 1.0, ownPointerSpeed: true, pointerSpeed: 1.5, linearPointer: false)
        check("macOS keeps this mouse's own speeds", m.speed.apply(to: m.port))
        m.speed = before.5
        check("system speeds restored", m.speed.apply(to: m.port))

        await m.select(spare)
        await m.resetActiveProfile()
        check("factory reset", m.settings == m.cleanSettings && m.buttons.allSatisfy { ButtonAction(bytes: $0.value) == ButtonAction(bytes: $0.key.button.factoryBytes) })
        if m.settings != m.cleanSettings { log("       settings: \(m.settings as Any)\n       status: \(m.status)") }
        for (slot, b) in m.buttons where ButtonAction(bytes: b) != ButtonAction(bytes: slot.button.factoryBytes) { log("       \(model.name(of: slot.button)) \(slot.layer): \(b) wanted \(slot.button.factoryBytes)") }
        if let sim = m.link as? SimulatedMouse {
            await simulatedOnly(app, m, sim, home: home, spare: spare, check: check, settle: settle)
            m = app.mouse!
        }
        await m.delete(spare)
        for key in m.record.macActions.keys where before.3[key] == nil { m.forget(key) }
        await m.refresh()
        check("rules for a deleted profile are gone", m.record.appRules == before.4)
        check("original profile untouched", m.active == home && m.settings == before.0 && m.buttons == before.1 && m.profiles == before.2)
        log(failures == 0 ? "All app checks passed." : "\(failures) app checks failed.")
        exit(failures == 0 ? 0 : 1)
    }

    /// Slow answers, lost answers and mice coming and going, which can't be arranged on a real mouse.
    private static func simulatedOnly(_ app: AppModel, _ m: Mouse, _ sim: SimulatedMouse, home: Int, spare: Int,
                                      check: (String, Bool) -> Void, settle: () async -> Void) async {
        let side = ButtonSlot(MouseButton(id: 0x40)!, .normal)
        await m.select(spare)
        m.setStages(DPIStages(values: [700, 900], active: 1))
        await settle()

        // A change while the next profile is still being read.
        sim.delay = 0.004
        let homeStages = try? NagaMouse(sim).stages(profile: home)
        let switching = Task { await m.select(home) }
        try? await Task.sleep(for: .milliseconds(60))
        check("the old profile stays on screen until the new one is read", m.active == spare && m.next == home)
        m.setStages(DPIStages(values: [700, 900], active: 2))
        await switching.value
        await settle()
        check("a change during a switch doesn't reach the new profile", (try? NagaMouse(sim).stages(profile: home)) == homeStages)

        // A change while the mouse is being read again.
        let reading = Task { await m.refresh() }
        try? await Task.sleep(for: .milliseconds(40))
        let rate: PollingRate = m.settings?.polling == .hz500 ? .hz1000 : .hz500, old = m.settings!.polling
        m.change(\.polling, to: rate) { try $0.setPolling($1, profile: $2) }
        await reading.value
        await settle()
        check("an older reading doesn't undo a change on screen", m.settings?.polling == rate)
        m.change(\.polling, to: old) { try $0.setPolling($1, profile: $2) }
        await settle()
        sim.delay = 0

        // The mouse's own button moved it, and the app hasn't noticed yet.
        await m.pressProfileButton(spare)
        let spareStages = try? NagaMouse(sim).stages(profile: spare)
        m.setStages(DPIStages(values: [1000], active: 1))
        await settle()
        check("nothing is written after the mouse switched by itself", (try? NagaMouse(sim).stages(profile: home)) == homeStages
            && (try? NagaMouse(sim).stages(profile: spare)) == spareStages && m.active == spare)

        // The mouse takes a Mac action, but its answer is lost.
        sim.dropsAnswersToWrites = true
        await m.assign(.mac(.openLink("https://example.com")), to: side)
        sim.dropsAnswersToWrites = false
        await m.refresh()
        check("a Mac action survives a lost answer", m.assignment(side) == .mac(.openLink("https://example.com")))
        await m.resetButton(side)

        // Two mice of a kind without serial numbers, asleep, with settings saved from before.
        let kept = app.mice, model = m.model
        app.unplugAll()
        app.keep(MouseRecord(model: model.id, profileNames: [1: "Kept"]), for: model.id)
        let a = SimulatedMouse(model, serial: "SIM000000A"), b = SimulatedMouse(model, serial: "SIM000000B")
        (a.isAsleep, b.isAsleep) = (true, true)
        await app.plugIn(a, location: 1)
        await app.plugIn(b, location: 2)
        check("two sleeping mice are both kept", app.mice.count == 2 && app.mice.allSatisfy { $0.phase == .asleep })
        a.isAsleep = false
        await app.pollNow()
        // Outside the demo it would be found again here.
        await app.plugIn(a, location: 1)
        check("a mouse that wakes gets the settings saved before", app.mice.first { $0.id == "SIM000000A" }?.record.profileNames[1] == "Kept")
        b.isAsleep = false
        await app.pollNow()
        await app.plugIn(b, location: 2)
        check("and the other one doesn't", app.mice.first { $0.id == "SIM000000B" }?.record.profileNames.isEmpty == true && app.shown.count == 2)

        // The cable joins the dongle, then goes.
        let cable = SimulatedMouse(model, serial: "SIM000000A", isWireless: false)
        await app.plugIn(cable)
        check("the cable takes over from the dongle", app.mice.count == 2 && app.mice.first { $0.id == "SIM000000A" }?.link === cable)
        await app.plugIn(a)
        check("the dongle doesn't take it back", app.mice.count == 2 && app.mice.first { $0.id == "SIM000000A" }?.link === cable)

        // Hidden shortcuts of two mice never meet.
        for mouse in app.mice { await mouse.assign(.mac(.openLink("https://\(mouse.id).example.com")), to: side) }
        let relays = app.mice.compactMap { $0.buttons[side] }
        check("two mice get different hidden shortcuts", relays.count == 2 && relays[0] != relays[1] && app.macActions.count >= 2)

        app.unplugAll()
        await app.show([sim])
        guard let again = app.mouse, kept.contains(where: { $0.id == again.id }) else { return check("the first mouse is back", false) }
    }
}
#endif
