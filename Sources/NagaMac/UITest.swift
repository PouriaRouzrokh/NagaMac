#if DEBUG
import AppKit
import NagaCore

/// Types and presses in the real window with events sent to this app only.
@MainActor enum UITest {
    static func run(_ app: AppModel, _ m: Mouse, spare: Int, check: (String, Bool) -> Void, settle: () async -> Void) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        NSApp.activate()
        guard let window = mainWindow else {
            return check("window, found \(NSApp.windows.map { ($0.className, $0.title, $0.isVisible) })", false)
        }
        window.makeKeyAndOrderFront(nil)

        func send(_ type: NSEvent.EventType, _ text: String, code: UInt16, flags: NSEvent.ModifierFlags = [], to w: NSWindow) {
            let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            NSApp.postEvent(e, atStart: false)
        }
        func type(_ text: String, to w: NSWindow) async {
            for c in text { send(.keyDown, String(c), code: UInt16(Key.named(String(c))?.macCode ?? 0), to: w); await pause(30) }
        }
        func tapCommand(to w: NSWindow) async {
            send(.flagsChanged, "", code: 55, flags: .command, to: w); await pause(40)
            send(.flagsChanged, "", code: 55, to: w); await pause(80)
        }
        func fields(_ v: NSView) -> [NSTextField] { ((v as? NSTextField).map { $0.isEditable ? [$0] : [] } ?? []) + v.subviews.flatMap(fields) }

        // Typing a DPI.
        app.pane = .pointer
        m.change(\.stages, to: .factory) { try $0.setStages($1, profile: $2) }
        await settle(); await pause(400)
        let boxes = fields(window.contentView!).filter { Int($0.stringValue) != nil }
        check("a box for each DPI stage, fastest first", boxes.map(\.stringValue) == ["6400", "3200", "1600", "800", "400"])
        if let box = boxes.first {
            window.makeFirstResponder(box)
            box.currentEditor()?.selectAll(nil)
            await type("14500", to: window)
            send(.keyDown, "\r", code: 36, to: window)
            await pause(300); await settle(); await m.refresh()
            check("typed DPI is stored", m.settings?.stages == DPIStages(values: [400, 800, 1600, 3200, 14_500], active: 3))
            window.makeFirstResponder(nil)
        }

        // Renaming while the test page is open.
        app.pane = .test
        await pause(500)
        app.renaming = spare
        await pause(700)
        if let box = window.attachedSheet ?? NSApp.modalWindow {
            (box.firstResponder as? NSText)?.selectAll(nil)
            await type("Work", to: box)
            send(.keyDown, "\r", code: 36, to: box)
            await pause(500)
            check("a profile can be renamed on the test page", m.name(of: spare).lowercased() == "work")
        } else { check("rename box opened", false) }

        // A double ⌘ on the test page, then in the recorder.
        let side = ButtonSlot(MouseButton(id: 0x40)!, .normal)
        let twice = ButtonAction.doublePress(Shortcut(.command, usage: 0))
        guard m.model.hasDoublePress else { return }
        await m.assign(.device(twice), to: side)
        await tapCommand(to: window); await tapCommand(to: window)
        await pause(300)
        await shot("test")
        check("the test page sees a double press", app.lastSeen == .device(twice))
        app.pane = .buttons
        await pause(700)
        await shot("buttons")
        func clickRecorder() async {
            let box = app.recorderFrame, at = NSPoint(x: box.midX, y: window.contentView!.frame.height - box.midY)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                   windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!, atStart: false)
                await pause(60)
            }
            await pause(300)
        }
        await clickRecorder()
        await tapCommand(to: window); await tapCommand(to: window)
        await pause(300)
        check("the recorder takes a double press", app.lastRecorded == twice)
        await clickRecorder()
        send(.keyDown, "k", code: 40, flags: .command, to: window)
        await pause(900)
        await shot("recorded")
        check("the recorder takes a single press", app.lastRecorded == .shortcut(Shortcut(.command, "K")!))
        await clickRecorder()
        send(.flagsChanged, "", code: 59, flags: .control, to: window); await pause(40)
        send(.flagsChanged, "", code: 59, to: window); await pause(1200)
        send(.keyDown, "\u{F702}", code: 123, flags: [.function, .numericPad], to: window)
        await pause(900)
        await shot("steps")
        check("the recorder takes ⌃ then ← one at a time", app.lastRecorded == .shortcut(Shortcut(.control, "←")!))
        await m.assign(.device(.shortcut(Shortcut(.control, "←")!)), to: side)
        await m.refresh()
        check("⌃← is stored", m.assignment(side) == .device(.shortcut(Shortcut(.control, "←")!)))
        app.pane = .pointer
        m.change(\.stages, to: .factory) { try $0.setStages($1, profile: $2) }
        await settle(); await pause(300)
        await shot("pointer")
    }

    private static var mainWindow: NSWindow? { NSApp.windows.first { $0.canBecomeMain } }

    /// Asks the test script, which may record the screen, for a picture of the window.
    static func shot(_ name: String) async {
        guard let dir = UserDefaults.standard.string(forKey: "shots"), let v = mainWindow else { return }
        let request = URL(filePath: dir).appending(path: "request")
        try? "\(v.windowNumber) \(name)".write(to: request, atomically: true, encoding: .utf8)
        for _ in 0..<30 where FileManager.default.fileExists(atPath: request.path) { try? await Task.sleep(for: .milliseconds(100)) }
    }
}
#endif
