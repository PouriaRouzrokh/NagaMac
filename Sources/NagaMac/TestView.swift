import AppKit
import NagaCore
import SwiftUI

/// Shows what each press really sends, so every button can be checked.
struct TestView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var page = UUID()
    @State private var log: [(id: Int, text: String, buttons: String)] = []
    @State private var confirmed: Set<ButtonSlot> = []
    @State private var monitor: Any?
    @State private var count = 0
    @State private var capture = PressCapture()

    private var testable: [ButtonSlot] {
        mouse.present.map { ButtonSlot($0, .normal) }.filter {
            switch mouse.assignment($0) {
            case .mac, .device(.shortcut), .device(.doublePress), .device(.mouse): true
            default: false
            }
        }
    }

    var body: some View {
        let testable = testable
        HStack(alignment: .top, spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    HStack(spacing: 8) {
                        Text("Press each button on your mouse. Nothing is carried out here.").foregroundStyle(.secondary)
                        InfoTip("Shortcuts that macOS or another app already uses go to them, so they may not show here. DPI, wheel mode and profile buttons work inside the mouse and never show.")
                    }
                    MouseMap(mouse: mouse, lit: Set(confirmed.map(\.button))) { b in
                        let slot = ButtonSlot(b, .normal), canTest = testable.contains(slot)
                        ButtonCell(name: mouse.model.name(of: b), value: mouse.title(mouse.assignment(slot)), isSelected: confirmed.contains(slot), isQuiet: !canTest, mark: confirmed.contains(slot) ? "checkmark.circle.fill" : nil)
                            .opacity(canTest ? 1 : 0.5)
                            .help(canTest ? "" : "This works inside the mouse, so there's nothing to show here")
                    }
                }
                .padding(20)
                .frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("What arrived").font(.title3.weight(.semibold))
                    Spacer()
                    if !log.isEmpty { Button("Clear") { log = []; confirmed = [] } }
                }
                if log.isEmpty { Text("Nothing yet").foregroundStyle(.secondary) }
                ForEach(log, id: \.id) { entry in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.text).font(.body.weight(.medium))
                        Text(entry.buttons.isEmpty ? "Not from this profile" : entry.buttons).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(20).frame(width: 280)
        }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
        .onChange(of: app.lastFired) { _, fired in
            if let fired, let action = app.macActions[fired] { arrived(.mac(action)) }
        }
    }

    private func start() {
        app.testPages.insert(page)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { event in
            switch event.type {
            case .keyDown, .flagsChanged:
                // Leave typing alone, in the rename box for example.
                if event.window?.sheetParent != nil || event.window?.firstResponder is NSText { return event }
                switch capture.press(event) {
                case .once(let s): arrived(.device(.shortcut(s)))
                case .twice(let s): arrived(.device(.doublePress(s)))
                case nil: break
                }
                return event.type == .keyDown ? nil : event
            case .scrollWheel:
                let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
                if dx != 0 { arrived(.device(.mouse(dx > 0 ? .scrollLeft : .scrollRight)), quiet: true) }
                // Natural scrolling flips the sign, so undo it to name the wheel's real direction.
                if dy != 0 { arrived(.device(.mouse((dy > 0) != event.isDirectionInvertedFromDevice ? .scrollUp : .scrollDown)), quiet: true) }
                return event
            default:
                if let f = [0: MouseFunction.left, 1: .right, 2: .middle, 3: .back, 4: .forward][event.buttonNumber] { arrived(.device(.mouse(f))) }
                return event
            }
        }
    }

    private func stop() {
        app.testPages.remove(page)
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func arrived(_ a: Assignment, quiet: Bool = false) {
        #if DEBUG
        app.lastSeen = a
        #endif
        let matches = testable.filter { mouse.assignment($0) == a }
        confirmed.formUnion(matches)
        let name = mouse.title(a)
        if quiet, log.first?.text == name { return }
        count += 1
        log.insert((count, name, matches.map { mouse.model.name(of: $0.button) }.joined(separator: ", ")), at: 0)
        if log.count > 8 { log.removeLast() }
    }
}
