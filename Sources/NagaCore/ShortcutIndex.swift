import AppKit
import Carbon

/// One place a shortcut is already in use.
public struct ShortcutUse: Hashable, Sendable {
    public enum Reach: Int, Comparable, Sendable {
        /// Works everywhere, whichever app is in front.
        case everywhere = 0
        /// Works only while its app is in front.
        case inApp = 1
        /// A convention most apps follow, such as Copy.
        case common = 2
        public static func < (a: Reach, b: Reach) -> Bool { a.rawValue < b.rawValue }
    }

    public var shortcut: Shortcut
    public var owner: String
    public var action: String
    public var reach: Reach

    public init(_ shortcut: Shortcut, owner: String, action: String, reach: Reach) {
        self.shortcut = shortcut
        self.owner = owner
        self.action = action
        self.reach = reach
    }
}

public struct ShortcutIndex: Sendable {
    public private(set) var uses: [ShortcutUse]
    private var byShortcut: [Shortcut: [ShortcutUse]]

    public init(_ uses: [ShortcutUse]) {
        var seen = Set<ShortcutUse>()
        self.uses = uses.filter { seen.insert($0).inserted }
        byShortcut = Dictionary(grouping: self.uses, by: \.shortcut).mapValues { $0.sorted { $0.reach < $1.reach } }
    }

    public func uses(of shortcut: Shortcut) -> [ShortcutUse] { byShortcut[shortcut] ?? [] }

    /// A shortcut nothing is known to use, for buttons that need any free one.
    public func firstFree(excluding taken: Set<Shortcut> = []) -> Shortcut? {
        let sets: [Modifiers] = [[.control, .option, .command], [.control, .option, .shift], .all]
        for modifiers in sets {
            for key in Key.all.prefix(36) {
                let s = Shortcut(modifiers, usage: key.usage)
                if uses(of: s).isEmpty, !taken.contains(s), !ShortcutScanner.isClaimed(s) { return s }
            }
        }
        return nil
    }
}

public enum ShortcutScanner {
    /// Everything that can be read without extra permission. Takes well under a second.
    public static func scan() -> [ShortcutUse] {
        macOS() + fixed() + common() + services() + appPreferences() + hammerspoon()
    }

    // MARK: macOS

    struct SystemShortcut { let id: Int; let name: String; let modifiers: Modifiers; let macCode: Int; let on: Bool }

    /// Shortcuts listed in System Settings > Keyboard, with their factory values.
    static let system: [SystemShortcut] = {
        func s(_ id: Int, _ name: String, _ m: Modifiers, _ code: Int, _ on: Bool = true) -> SystemShortcut {
            SystemShortcut(id: id, name: name, modifiers: m, macCode: code, on: on)
        }
        var list = [
            s(7, "Move focus to the menu bar", .control, 120), s(8, "Move focus to the Dock", .control, 99),
            s(9, "Move focus to the next window", .control, 118), s(10, "Move focus to the toolbar", .control, 96),
            s(11, "Move focus to the floating window", .control, 97), s(12, "Turn keyboard access on or off", .control, 122),
            s(13, "Change how Tab moves focus", .control, 98), s(57, "Move focus to status menus", .control, 100),
            s(27, "Next window in the app", .command, 50),
            s(28, "Screenshot to a file", [.command, .shift], 20), s(29, "Screenshot to the clipboard", [.command, .shift, .control], 20),
            s(30, "Screenshot of an area", [.command, .shift], 21),
            s(31, "Screenshot of an area to the clipboard", [.command, .shift, .control], 21),
            s(184, "Screenshot and recording tools", [.command, .shift], 23),
            s(32, "Mission Control", .control, 126), s(33, "Windows of the current app", .control, 125),
            s(36, "Show desktop", [], 103), s(52, "Show or hide the Dock", [.command, .option], 2),
            s(60, "Previous input source", .control, 49), s(61, "Next input source", [.control, .option], 49),
            s(64, "Spotlight", .command, 49), s(65, "Finder search window", [.command, .option], 49),
            s(79, "Desktop to the left", .control, 123), s(81, "Desktop to the right", .control, 124),
            s(98, "Help menu", [.command, .shift], 44), s(162, "Accessibility controls", [.command, .option], 96),
            s(59, "VoiceOver", .command, 96), s(21, "Invert colors", [.command, .option, .control], 28, false),
            s(25, "Increase contrast", [.command, .option, .control], 47, false),
            s(26, "Decrease contrast", [.command, .option, .control], 43, false),
            s(15, "Zoom on or off", [.command, .option], 28, false), s(17, "Zoom in", [.command, .option], 24, false),
            s(19, "Zoom out", [.command, .option], 27, false),
        ]
        for (i, code) in [18, 19, 20, 21, 23, 22, 26, 28, 25].enumerated() {
            list.append(s(118 + i, "Switch to Desktop \(i + 1)", .control, code, false))
        }
        return list
    }()

    static func macOS() -> [ShortcutUse] {
        let stored = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
        var uses = resolve(stored: stored).compactMap { _, name, shortcut in
            shortcut.map { ShortcutUse($0, owner: "macOS", action: name, reach: .everywhere) }
        }
        // The live list also has entries System Settings doesn't name.
        var named = Set((uses + fixed()).map(\.shortcut))
        var live: Unmanaged<CFArray>?
        if CopySymbolicHotKeys(&live) == noErr, let entries = live?.takeRetainedValue() as? [[String: Any]] {
            for e in entries where (e[kHISymbolicHotKeyEnabled as String] as? Bool) == true {
                guard let code = e[kHISymbolicHotKeyCode as String] as? Int,
                      let flags = e[kHISymbolicHotKeyModifiers as String] as? Int,
                      flags & ~0x1B00 == 0, // Skip fn (globe) shortcuts. The mouse can't send that key.
                      let s = Shortcut(Modifiers(carbon: flags), macCode: code), !named.contains(s),
                      !s.modifiers.isEmpty || (s.key?.name.hasPrefix("F") ?? false) else { continue }
                named.insert(s)
                uses.append(ShortcutUse(s, owner: "macOS", action: "System shortcut", reach: .everywhere))
            }
        }
        return uses
    }

    /// Combines the factory list with the user's changes. A nil shortcut means it's turned off.
    static func resolve(stored: [String: Any]) -> [(id: Int, name: String, shortcut: Shortcut?)] {
        system.map { item in
            let factory = Shortcut(item.modifiers, macCode: item.macCode)
            guard let entry = stored[String(item.id)] as? [String: Any] else { return (item.id, item.name, item.on ? factory : nil) }
            guard (entry["enabled"] as? NSNumber)?.boolValue == true else { return (item.id, item.name, nil) }
            guard let value = entry["value"] as? [String: Any], let p = value["parameters"] as? [Any], p.count >= 3,
                  let code = (p[1] as? NSNumber)?.intValue, let flags = (p[2] as? NSNumber)?.intValue
            else { return (item.id, item.name, factory) }
            return (item.id, item.name, Shortcut(Modifiers(cocoa: flags), macCode: code))
        }
    }

    /// The user's own shortcut for a macOS feature, for the ready-made list.
    public static func currentShortcut(systemID: Int) -> Shortcut? {
        let stored = UserDefaults(suiteName: "com.apple.symbolichotkeys")?.dictionary(forKey: "AppleSymbolicHotKeys") ?? [:]
        return resolve(stored: stored).first { $0.id == systemID }?.shortcut
    }

    static func fixed() -> [ShortcutUse] {
        let list: [(Modifiers, String, String)] = [
            (.command, "Tab", "Switch apps"), ([.command, .shift], "Tab", "Switch apps backward"),
            ([.command, .option], "Esc", "Force Quit"), ([.command, .control], "Q", "Lock screen"),
            ([.command, .shift], "Q", "Log out"), ([.command, .option, .shift], "Q", "Log out immediately"),
            ([.command, .control], "Space", "Emoji and symbols"),
        ]
        return list.compactMap { m, k, a in Shortcut(m, k).map { ShortcutUse($0, owner: "macOS", action: a, reach: .everywhere) } }
    }

    static func common() -> [ShortcutUse] {
        let list: [(Modifiers, String, String)] = [
            (.command, "C", "Copy"), (.command, "V", "Paste"), (.command, "X", "Cut"), (.command, "Z", "Undo"),
            ([.command, .shift], "Z", "Redo"), (.command, "A", "Select all"), (.command, "S", "Save"),
            ([.command, .shift], "S", "Save as"), (.command, "F", "Find"), (.command, "G", "Find next"),
            (.command, "N", "New"), (.command, "O", "Open"), (.command, "P", "Print"), (.command, "W", "Close window"),
            (.command, "T", "New tab"), ([.command, .shift], "T", "Reopen tab"), (.command, "Q", "Quit"), (.command, "H", "Hide app"),
            ([.command, .option], "H", "Hide other apps"), (.command, "M", "Minimize"), (.command, ",", "Settings"),
            (.command, "R", "Reload"), (.command, "B", "Bold"), (.command, "I", "Italic"), (.command, "U", "Underline"),
            (.command, "=", "Zoom in"), (.command, "-", "Zoom out"), (.command, "0", "Actual size"),
            (.command, "[", "Back"), (.command, "]", "Forward"), ([.command, .control], "F", "Full screen"),
            ([.command, .option, .shift], "V", "Paste and match style"),
        ]
        return list.compactMap { m, k, a in Shortcut(m, k).map { ShortcutUse($0, owner: "Most apps", action: a, reach: .common) } }
    }

    // MARK: Other apps

    static func services() -> [ShortcutUse] {
        guard let status = UserDefaults(suiteName: "pbs")?.dictionary(forKey: "NSServicesStatus") else { return [] }
        return status.compactMap { key, value in
            guard let text = (value as? [String: Any])?["key_equivalent"] as? String, let s = keyEquivalent(text) else { return nil }
            let parts = key.components(separatedBy: " - ")
            let name = parts.count > 1 && UUID(uuidString: parts[1]) == nil ? parts[1] : "Shortcuts app shortcut"
            return ShortcutUse(s, owner: "Services", action: name, reach: .everywhere)
        }
    }

    /// Parses "@$e" style text: @ command, $ shift, ~ option, ^ control.
    static func keyEquivalent(_ text: String) -> Shortcut? {
        var m: Modifiers = []
        var rest = Substring(text)
        let map: [Character: Modifiers] = ["@": .command, "$": .shift, "~": .option, "^": .control]
        while rest.count > 1, let c = rest.first, let add = map[c] { m.insert(add); rest = rest.dropFirst() }
        guard rest.count == 1 else { return nil }
        if rest.first!.isUppercase { m.insert(.shift) }
        return Shortcut(m, String(rest))
    }

    static func appPreferences() -> [ShortcutUse] {
        preferenceFiles().flatMap { owner, root in
            shortcuts(in: root).map { ShortcutUse($0.1, owner: owner, action: readable($0.0), reach: .everywhere) }
        }
    }

    /// Settings of sandboxed apps. macOS may ask the user for permission the first time.
    public static func scanSandboxedApps() -> [ShortcutUse] {
        let containers = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Containers")
        let apps = ["/Applications", "/Applications/Utilities"].flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: nil)) ?? [])
        }.filter { $0.pathExtension == "app" }
        return apps.flatMap { app -> [ShortcutUse] in
            guard let id = Bundle(url: app)?.bundleIdentifier, let root = plist(containers.appending(path: "\(id)/Data/Library/Preferences/\(id).plist"))
            else { return [] }
            let owner = app.deletingPathExtension().lastPathComponent
            return shortcuts(in: root).map { ShortcutUse($0.1, owner: owner, action: readable($0.0), reach: .everywhere) }
        }
    }

    /// Apps that react to a modifier key by itself, such as holding ⌘ to dictate.
    public static func modifierListeners() -> [(modifier: Modifiers, owner: String)] {
        preferenceFiles().flatMap { owner, root in
            root.values.compactMap { value -> (Modifiers, String)? in
                let data = (value as? Data) ?? (value as? String)?.data(using: .utf8)
                guard let data, data.count < 5000, data.first == UInt8(ascii: "{"),
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      json["kind"] as? String == "modifierOnly", let code = json["keyCode"] as? Int,
                      // Left-hand keys only, because those are the ones the mouse sends.
                      let modifier = [55: Modifiers.command, 56: .shift, 58: .option, 59: .control][code] else { return nil }
                return (modifier, owner)
            }
        }
    }

    private static func plist(_ url: URL) -> [String: Any]? {
        guard let data = try? Data(contentsOf: url), data.count < 5_000_000 else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }

    private static func preferenceFiles() -> [(String, [String: Any])] {
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Preferences")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.compactMap { file in
            let id = file.deletingPathExtension().lastPathComponent
            // Some of Apple's own files are protected, and opening one stops on a permission prompt.
            guard file.pathExtension == "plist", id != Bundle.main.bundleIdentifier,
                  !id.hasPrefix("com.apple.") || id == "com.apple.universalaccess",
                  let owner = appName(id), let root = plist(file) else { return nil }
            return (owner, root)
        }
    }

    /// Only apps that are still installed. Old preference files outlive deleted apps.
    static func appName(_ id: String) -> String? {
        if id == "com.apple.universalaccess" { return "macOS Accessibility" }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    /// Finds shortcuts in the formats Mac apps commonly save them in.
    static func shortcuts(in value: Any, name: String = "", depth: Int = 0) -> [(String, Shortcut)] {
        guard depth < 8 else { return [] }
        if let dict = value as? [String: Any] {
            if let s = shortcut(from: dict) { return [(name, s)] }
            return dict.flatMap { shortcuts(in: $0.value, name: $0.key, depth: depth + 1) }
        }
        if let list = value as? [Any] { return list.flatMap { shortcuts(in: $0, name: name, depth: depth + 1) } }
        if let text = value as? String, text.count < 5000, text.contains("eyCode"), let data = text.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) {
            return shortcuts(in: json, name: name, depth: depth + 1)
        }
        if let data = value as? Data, data.count < 5000, data.first == UInt8(ascii: "{"), let json = try? JSONSerialization.jsonObject(with: data) {
            return shortcuts(in: json, name: name, depth: depth + 1)
        }
        if let data = value as? Data, data.count < 5000, let archive = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
           let objects = archive["$objects"] as? [Any] {
            return objects.compactMap { ($0 as? [String: Any]).flatMap(shortcut(from:)) }.map { (name, $0) }
        }
        return []
    }

    static func shortcut(from d: [String: Any]) -> Shortcut? {
        func int(_ keys: String...) -> Int? { keys.lazy.compactMap { (d[$0] as? NSNumber)?.intValue }.first }
        guard d["kind"] as? String != "modifierOnly" else { return nil }
        if let code = int("carbonKeyCode") { return Shortcut(Modifiers(carbon: int("carbonModifiers") ?? 0), macCode: code) }
        guard let code = int("keyCode", "KeyCode"), code != 0xFFFF,
              let flags = int("modifierFlags", "modifierFlagsRawValue", "ModifierFlags", "modifiers") else { return nil }
        // Carbon modifiers fit in 16 bits. Cocoa ones start above that.
        let m = flags != 0 && flags < 0x10000 ? Modifiers(carbon: flags) : Modifiers(cocoa: flags)
        guard let s = Shortcut(m, macCode: code) else { return nil }
        return m.isEmpty && !(s.key!.name.hasPrefix("F") && s.key!.name.count > 1) ? nil : s
    }

    static func readable(_ key: String) -> String {
        var text = key
        for prefix in ["KeyboardShortcuts_", "Shortcut_"] where text.hasPrefix(prefix) { text.removeFirst(prefix.count) }
        text = text.replacingOccurrences(of: "AX_", with: "").replacingOccurrences(of: "_", with: " ")
        if text == text.uppercased() { return text.prefix(1) + text.dropFirst().lowercased() }
        text = text.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        return text.prefix(1).uppercased() + text.dropFirst().lowercased()
    }

    static func hammerspoon() -> [ShortcutUse] {
        let file = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".hammerspoon/init.lua")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return hammerspoon(text)
    }

    static func hammerspoon(_ lua: String) -> [ShortcutUse] {
        let pattern = #/hs\.hotkey\.bind(?:Spec)?\(\s*\{([^}]*)\}\s*,\s*["']([^"']+)["']/#
        return lua.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("--") }.compactMap { line in
            guard let match = line.firstMatch(of: pattern) else { return nil }
            let names = match.1.lowercased()
            var m: Modifiers = []
            if names.contains("cmd") || names.contains("command") || names.contains("⌘") { m.insert(.command) }
            if names.contains("alt") || names.contains("option") || names.contains("⌥") { m.insert(.option) }
            if names.contains("ctrl") || names.contains("control") || names.contains("⌃") { m.insert(.control) }
            if names.contains("shift") || names.contains("⇧") { m.insert(.shift) }
            return Shortcut(m, String(match.2)).map { ShortcutUse($0, owner: "Hammerspoon", action: "Your script", reach: .everywhere) }
        }
    }

    /// Asks macOS whether something holds this shortcut exclusively. Many apps don't, so false isn't proof it's free.
    public static func isClaimed(_ s: Shortcut) -> Bool {
        guard let code = s.key?.macCode else { return false }
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(code), s.modifiers.carbon, EventHotKeyID(signature: 0x4E_47_54_54, id: 1),
                                         GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return status == OSStatus(eventHotKeyExistsErr)
    }

    // MARK: Menus (needs Accessibility)

    /// Reads the menus of every open app, including menu bar apps. Can take several seconds.
    public static func scanMenus() -> [ShortcutUse] {
        guard AXIsProcessTrusted() else { return [] }
        let own = ProcessInfo.processInfo.processIdentifier
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy != .prohibited && $0.processIdentifier != own && !$0.isTerminated
        }
        let lock = NSLock()
        nonisolated(unsafe) var uses: [ShortcutUse] = []
        DispatchQueue.concurrentPerform(iterations: apps.count) { i in
            let app = apps[i]
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.5)
            let deadline = Date().addingTimeInterval(8)
            var found: [ShortcutUse] = []
            for (attribute, reach) in [(kAXMenuBarAttribute, ShortcutUse.Reach.inApp), ("AXExtrasMenuBar", .everywhere)] {
                guard let bar = copy(element, attribute), CFGetTypeID(bar) == AXUIElementGetTypeID() else { continue }
                walk(bar as! AXUIElement, owner: app.localizedName ?? "An app", reach: reach, depth: 0, deadline: deadline, into: &found)
            }
            lock.withLock { uses += found }
        }
        return uses
    }

    private static func copy(_ e: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, attribute as CFString, &value) == .success ? value : nil
    }

    private static func walk(_ e: AXUIElement, owner: String, reach: ShortcutUse.Reach, depth: Int, deadline: Date,
                             into uses: inout [ShortcutUse]) {
        guard depth < 7, Date() < deadline, let children = copy(e, kAXChildrenAttribute) as? [AXUIElement] else { return }
        for child in children {
            if let s = menuShortcut(child) {
                let title = (copy(child, kAXTitleAttribute) as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Menu command"
                uses.append(ShortcutUse(s, owner: owner, action: title, reach: reach))
            }
            walk(child, owner: owner, reach: reach, depth: depth + 1, deadline: deadline, into: &uses)
        }
    }

    private static func menuShortcut(_ e: AXUIElement) -> Shortcut? {
        let flags = (copy(e, kAXMenuItemCmdModifiersAttribute) as? NSNumber)?.intValue ?? 0
        guard flags & 0x10 == 0 else { return nil } // Needs the fn (globe) key.
        var m: Modifiers = flags & 8 == 0 ? .command : []
        if flags & 1 != 0 { m.insert(.shift) }
        if flags & 2 != 0 { m.insert(.option) }
        if flags & 4 != 0 { m.insert(.control) }
        if let char = copy(e, kAXMenuItemCmdCharAttribute) as? String, char.count == 1, let s = Shortcut(m, char) { return s }
        if let code = (copy(e, kAXMenuItemCmdVirtualKeyAttribute) as? NSNumber)?.intValue, code != 0 { return Shortcut(m, macCode: code) }
        return nil
    }
}
