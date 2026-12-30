import Foundation

/// What Citrix Workspace does with the keys it's sent.
public enum Citrix {
    public static let viewerID = "com.citrix.receiver.icaviewer.mac"

    public static let altHelp = "Citrix Viewer ignores Alt until you change one of its settings. In Citrix Workspace, open Settings, then Keyboard, set Keyboard input mode to Scancode, and reconnect. After that, copy and paste in Citrix with ⌃C and ⌃V, because ⌘ becomes the Windows key."

    /// Outside Scancode mode, Citrix Viewer removes ⌥ from every shortcut that has no ⌘, so Windows never sees Alt.
    public static var dropsAlt: Bool {
        let file = URL.homeDirectory.appending(path: "Library/Application Support/Citrix Receiver/Config")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return false }
        return inputMode(in: text).caseInsensitiveCompare("Scancode") != .orderedSame
    }

    static func inputMode(in config: String) -> String {
        for line in config.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0].caseInsensitiveCompare("KeyboardInputMode") == .orderedSame { return parts[1] }
        }
        return "Automatic"
    }
}
