import AppKit
import Carbon
import NagaCore
import SwiftUI

/// Records a shortcut from the keyboard, or lets it be built from the switches and the key list.
struct ShortcutRecorder: View {
    let platform: Platform
    /// Only some mice can keep a double press.
    var allowsDouble = true
    /// Either a shortcut or a double press.
    @Binding var action: ButtonAction?
    @State private var modifiers: Modifiers = []
    @State private var usage: UInt8?
    @State private var twice = false
    @State private var recording = false
    @State private var capture = PressCapture()
    @State private var entry = StepEntry()
    @State private var finish: Task<Void, Never>?
    @State private var monitor: Any?
    @State private var hotKeyMode: UnsafeMutableRawPointer?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { recording ? stop() : start() } label: {
                Text(recording && action == nil ? "Press the keys…" : action?.name(on: platform) ?? "Click to record")
                    .font(action != nil ? .title2.weight(.semibold) : .body).foregroundStyle(action == nil ? .secondary : .primary)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                    .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(recording ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: recording ? 2 : 0.5) }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Record shortcut")
            .help(allowsDouble ? "Click, then press the keys. Press twice quickly for a double press." : "Click, then press the keys.")
            #if DEBUG
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { AppModel.shared.recorderFrame = $0 }
            #endif
            if recording {
                Text("If the Mac reacts to the keys, tap them one at a time: ⌃, let go, then ←." + (allowsDouble ? " Press twice quickly for a double press." : ""))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                modifierToggle("⌃", .control, "Control", "Ctrl")
                modifierToggle("⌥", .option, "Option", "Alt")
                modifierToggle("⇧", .shift, "Shift", "Shift")
                modifierToggle("⌘", .command, "Command", "Win")
            }
            HStack(spacing: 8) {
                Picker("Key", selection: Binding(get: { usage }, set: { usage = $0; build() })) {
                    Text("Choose key").tag(UInt8?.none)
                    Text("No other key").tag(UInt8?.some(0))
                    Divider()
                    ForEach(Key.all(on: platform)) { Text($0.name(on: platform)).tag(UInt8?.some($0.usage)) }
                }
                .labelsHidden()
                if allowsDouble { Picker("Press", selection: Binding(get: { twice }, set: { twice = $0; build() })) {
                    Text("Once").tag(false)
                    Text("Twice").tag(true)
                }
                .labelsHidden().pickerStyle(.segmented).fixedSize() }
            }
        }
        .onAppear(perform: read)
        .onChange(of: action) { read() }
        .onDisappear(perform: stop)
    }

    private func modifierToggle(_ symbol: String, _ m: Modifiers, _ mac: String, _ windows: String) -> some View {
        Toggle(isOn: Binding(get: { modifiers.contains(m) }, set: { on in
            if on { modifiers.insert(m) } else { modifiers.remove(m) }
            build()
        })) { Text(platform == .mac ? symbol : platform == .windows ? windows : "\(symbol) \(windows)").lineLimit(1).frame(maxWidth: .infinity) }
        .toggleStyle(.button).help(platform == .windows ? windows : mac).accessibilityLabel(platform == .windows ? windows : mac)
    }

    /// Fills the controls from the action.
    private func read() {
        switch action {
        case .shortcut(let s): (modifiers, usage, twice) = (s.modifiers, s.usage, false)
        case .doublePress(let s): (modifiers, usage, twice) = (s.modifiers, s.usage, true)
        default: break
        }
    }

    /// Makes the action from the controls, once they're enough for one.
    private func build() {
        guard let usage, case let s = Shortcut(modifiers, usage: usage), s.isValid else { action = nil; return }
        action = twice ? .doublePress(s) : .shortcut(s)
    }

    private func start() {
        recording = true
        capture = PressCapture()
        entry = StepEntry()
        action = nil
        (modifiers, usage, twice) = ([], nil, false)
        // Lets system shortcuts be recorded too. macOS only allows it with Accessibility permission.
        if AXIsProcessTrusted() { hotKeyMode = PushSymbolicHotKeyMode(OptionBits(kHIHotKeyModeAllDisabled)) }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged, .leftMouseDown]) { event in
            guard event.type != .leftMouseDown else { stop(); return event }
            finish?.cancel()
            if let press = capture.press(event) { recorded(entry.add(press)) }
            return nil
        }
    }

    private func recorded(_ press: PressCapture.Press) {
        #if DEBUG
        defer { AppModel.shared.lastRecorded = action }
        #endif
        switch press {
        case .twice(let s):
            action = allowsDouble ? .doublePress(s) : .shortcut(s)
            stop()
        case .once(let s):
            action = .shortcut(s)
            // Wait to see whether the same keys come again, and longer after a modifier, because its key may follow.
            finish = Task {
                try? await Task.sleep(for: .seconds(s.usage == 0 ? 3 : PressCapture.window + 0.1))
                if !Task.isCancelled { stop() }
            }
        }
    }

    private func stop() {
        recording = false
        finish?.cancel()
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let hotKeyMode { PopSymbolicHotKeyMode(hotKeyMode) }
        hotKeyMode = nil
    }
}

extension PressCapture {
    /// Reads a key or modifier event. Nil when nothing is complete yet.
    mutating func press(_ event: NSEvent) -> Press? {
        let held = Modifiers(cocoa: Int(event.modifierFlags.rawValue))
        if event.type == .flagsChanged { return modifiers(held, at: event.timestamp) }
        guard !event.isARepeat, let s = Shortcut(held, macCode: Int(event.keyCode)) else { return nil }
        return key(s, at: event.timestamp)
    }
}
