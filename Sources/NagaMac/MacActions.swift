import AppKit
import Carbon
import NagaCore

/// Something the Mac does rather than the mouse. The button sends a hidden F13–F20 combination and the app reacts to it.
enum MacAction: Hashable, Codable {
    case openApp(path: String)
    case openLink(String)
    case typeText(String)
    case runShortcut(name: String)

    var name: String {
        switch self {
        case .openApp(let path): "Open " + FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
        case .openLink(let link): "Open " + (URL(string: link)?.host() ?? (link as NSString).lastPathComponent)
        case .typeText(let text): "Type “\(text.prefix(18))\(text.count > 18 ? "…" : "")”"
        case .runShortcut(let name): "Run \(name)"
        }
    }

    /// Turns what someone typed into something that can be opened, or nil.
    static func url(for link: String) -> URL? {
        let text = link.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.hasPrefix("/") || text.hasPrefix("~") { return URL(filePath: (text as NSString).expandingTildeInPath) }
        if text.range(of: "^[A-Za-z][A-Za-z0-9+.-]*:", options: .regularExpression) != nil, !text.hasPrefix("localhost") { return URL(string: text) }
        return text.contains(".") && !text.contains(" ") ? URL(string: "https://" + text) : nil
    }

    /// Returns a message when it couldn't be done.
    @MainActor func perform() -> String? {
        switch self {
        case .openApp(let path):
            guard FileManager.default.fileExists(atPath: path) else { return "That app is no longer at \(path)." }
            NSWorkspace.shared.openApplication(at: URL(filePath: path), configuration: .init())
        case .openLink(let link):
            guard let url = Self.url(for: link), NSWorkspace.shared.open(url) else { return "Couldn't open \(link)." }
        case .typeText(let text):
            guard AXIsProcessTrusted() else { return "Typing text needs Accessibility permission. Turn it on under Device." }
            Self.type(text)
        case .runShortcut(let name):
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/shortcuts")
            process.arguments = ["run", name]
            do { try process.run() } catch { return "Couldn't run the shortcut \(name)." }
        }
        return nil
    }

    private static func type(_ text: String) {
        DispatchQueue.global(qos: .userInteractive).async {
            let source = CGEventSource(stateID: .privateState)
            for character in text {
                let units = Array(String(character == "\n" ? "\r" : character).utf16)
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                    event?.flags = []
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event?.post(tap: .cghidEventTap)
                }
                usleep(2000)
            }
        }
    }
}

/// Listens for the hidden combinations. This needs no permission.
@MainActor final class HotkeyCenter {
    static let shared = HotkeyCenter()

    /// 88 combinations no keyboard can easily produce by accident.
    static let relays: [Shortcut] = {
        let sets: [Modifiers] = [.all, [.control, .option, .shift], [.control, .option, .command], [.control, .shift, .command],
                                 [.option, .shift, .command], [.control, .option], [.control, .shift], [.control, .command],
                                 [.option, .shift], [.option, .command], [.shift, .command]]
        return sets.flatMap { m in (13...20).compactMap { Shortcut(m, "F\($0)") } }
    }()

    var onPress: ((Shortcut) -> Void)?
    private var registered: [UInt32: (Shortcut, EventHotKeyRef)] = [:]
    private var nextID: UInt32 = 1
    private var handler: EventHandlerRef?

    func listen(for shortcuts: [Shortcut]) {
        installHandler()
        for (_, ref) in registered.values { UnregisterEventHotKey(ref) }
        registered = [:]
        for s in shortcuts {
            guard let code = s.key?.macCode else { continue }
            var ref: EventHotKeyRef?
            let id = EventHotKeyID(signature: 0x4E_41_47_41, id: nextID)
            if RegisterEventHotKey(UInt32(code), s.modifiers.carbon, id, GetEventDispatcherTarget(), 0, &ref) == noErr, let ref {
                registered[nextID] = (s, ref)
            }
            nextID += 1
        }
    }

    #if DEBUG
    func simulate(_ shortcut: Shortcut) -> Bool {
        guard let id = registered.first(where: { $0.value.0 == shortcut })?.key else { return false }
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
        var hotKey = EventHotKeyID(signature: 0x4E_41_47_41, id: id)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &hotKey)
        return SendEventToEventTarget(event, GetEventDispatcherTarget()) == noErr
    }
    #endif

    private func installHandler() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let number = id.id
            MainActor.assumeIsolated {
                if let (shortcut, _) = HotkeyCenter.shared.registered[number] { HotkeyCenter.shared.onPress?(shortcut) }
            }
            return noErr
        }, 1, &spec, nil, &handler)
    }
}
