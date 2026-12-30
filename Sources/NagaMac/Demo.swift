#if DEBUG
import AppKit
import NagaCore

/// "-demo <scene>" runs the whole app on simulated mice. It never touches a real mouse or the saved settings. With "-shots", it takes pictures and quits.
@MainActor enum Demo {
    static func run(_ m: AppModel) {
        let scene = UserDefaults.standard.string(forKey: "demo") ?? ""
        Task {
            if let look = UserDefaults.standard.string(forKey: "look") { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
            switch scene {
            case "none": await m.show([])
            case "welcome": m.isWelcoming = true; await m.show([])
            case "bluetooth": await m.show([], bluetooth: [.nagaV2Pro])
            case "unsupported": await m.show([], unsupported: [.init(name: "Razer Naga X", productID: 0x96)])
            case "asleep":
                let sim = SimulatedMouse(.nagaV3Pro)
                sim.isAsleep = true
                await m.show([sim])
            case "several":
                await m.show([SimulatedMouse(.nagaV3Pro), SimulatedMouse(.nagaV2Pro, serial: "SIM0000002", isWireless: false), SimulatedMouse(.nagaV2HyperSpeed, serial: "SIM0000003")])
                await fill(m, m.mice[0])
                m.mice[2].setNickname("Office mouse")
            default:
                await m.show([SimulatedMouse(MouseModel.id(scene) ?? .nagaV3Pro)])
                if !CommandLine.arguments.contains("-selftest") { await fill(m, m.mice[0], windows: scene == "windows") }
            }
            await m.scan(deep: false)
            if CommandLine.arguments.contains("-selftest") { await SelfTest.run(m) }
            if UserDefaults.standard.string(forKey: "shots") != nil { await takePictures(m, scene) }
        }
    }

    /// Made-up profiles and buttons.
    private static func fill(_ m: AppModel, _ mouse: Mouse, windows: Bool = false) async {
        func side(_ n: UInt8) -> ButtonSlot { ButtonSlot(MouseButton(id: 0x3F + n)!, .normal) }
        func keys(_ modifiers: Modifiers, _ key: String) -> Assignment { .device(.shortcut(Shortcut(modifiers, key)!)) }
        let actions: [(ButtonSlot, Assignment)] = [
            (side(1), keys(.command, "C")), (side(2), keys(.command, "V")), (side(3), keys(.command, "Z")),
            (side(4), keys([.command, .shift], "4")), (side(5), keys(.control, "←")), (side(6), keys(.control, "→")),
            (side(7), .mac(.openApp(path: "/System/Applications/Mail.app"))), (side(8), .mac(.openLink("https://calendar.google.com"))),
            (side(9), mouse.model.hasDoublePress ? .device(.doublePress(Shortcut(.command, usage: 0))) : keys(.command, "Tab")),
            (side(10), .device(.media(.mute))), (side(11), .device(.sniper(400))), (side(12), keys([.control, .option], "Space")),
        ]
        if mouse.plate == nil { mouse.record.plate = .twelve }
        for (slot, action) in actions { await mouse.assign(action, to: slot) }
        mouse.rename(1, to: "Everyday")
        if mouse.hasProfiles {
            await mouse.addProfile(named: "Editing", for: .mac, in: ["com.apple.iMovieApp", "com.apple.Preview"])
            await mouse.addProfile(named: "Office PC", for: .windows, in: [windows ? Citrix.viewerID : "com.apple.ScreenSharing"], converting: !windows)
            if windows { await mouse.assign(keys(.option, "Q"), to: side(6)) } else { await mouse.select(1) }
        }
        mouse.status = .idle
    }

    private static func takePictures(_ m: AppModel, _ scene: String) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        await pause(2200)
        if m.mice.isEmpty || scene == "asleep" { await UITest.shot(scene) } else if scene == "windows" { await UITest.shot("windows") } else {
            for pane in Pane.allCases where pane != .lights || !m.mouse!.model.lights.isEmpty {
                m.pane = pane
                await pause(700)
                await UITest.shot(pane.rawValue.lowercased().replacingOccurrences(of: " ", with: "-"))
            }
            m.pane = .buttons
            if m.mouse!.hasProfiles {
                m.isAddingProfile = true
                await pause(900)
                await UITest.shot("new-profile")
                m.isAddingProfile = false
                await pause(600)
            }
            m.isWelcoming = true
            await pause(900)
            await UITest.shot("found")
            m.isWelcoming = false
            await pause(600)
            m.demoFirstButton = true
            m.isWelcoming = true
            await pause(900)
            await UITest.shot("first-button")
        }
        exit(0)
    }
}
#endif
