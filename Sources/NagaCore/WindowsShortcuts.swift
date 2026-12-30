/// Shortcuts built into Windows. Other Windows programs can't be checked from a Mac.
public enum WindowsShortcuts {
    public static let owner = "Windows"

    private static let system: [(Modifiers, String, String)] = [
        (.command, "D", "Show desktop"), (.command, "E", "File Explorer"), (.command, "L", "Lock the computer"),
        (.command, "Tab", "Task View"), (.option, "Tab", "Switch apps"), (.option, "F4", "Close the window"),
        ([.control, .shift], "Esc", "Task Manager"), ([.command, .shift], "S", "Screenshot of an area"), (.command, "V", "Clipboard history"),
        (.command, "←", "Snap window left"), (.command, "→", "Snap window right"), (.command, "↑", "Maximize window"), (.command, "↓", "Minimize window"),
        ([.command, .shift], "←", "Move window to the left monitor"), ([.command, .shift], "→", "Move window to the right monitor"),
        ([.command, .control], "←", "Previous virtual desktop"), ([.command, .control], "→", "Next virtual desktop"),
        ([.command, .control], "D", "New virtual desktop"), ([.command, .control], "F4", "Close virtual desktop"),
        (.command, "I", "Settings"), (.command, "S", "Search"), (.command, "Q", "Search"), (.command, "R", "Run"), (.command, "X", "Quick Link menu"),
        (.command, "A", "Quick settings"), (.command, "N", "Notifications"), (.command, "M", "Minimize all windows"),
        ([.command, .shift], "M", "Restore minimized windows"), (.command, "P", "Choose a display"), (.command, "K", "Cast"),
        (.command, "H", "Voice typing"), (.command, ".", "Emoji panel"), (.command, ";", "Emoji panel"), (.command, "U", "Accessibility settings"),
        (.command, "Z", "Snap layouts"), (.command, "W", "Widgets"), (.command, "G", "Game Bar"), (.command, "B", "Focus the notification area"),
        (.command, "T", "Cycle through the taskbar"), (.command, ",", "Peek at the desktop"), (.command, "Pause", "System information"),
        (.command, "Space", "Switch keyboard layout"), (.command, "=", "Magnifier, zoom in"), (.command, "-", "Magnifier, zoom out"),
        (.command, "Print Screen", "Save a screenshot"), ([], "Print Screen", "Screenshot"), (.option, "Print Screen", "Screenshot of the window"),
        ([.command, .control], "Return", "Narrator"), ([.command, .control, .shift], "B", "Restart the graphics driver"),
        (.control, "Esc", "Start menu"), (.option, "Esc", "Next window"), (.option, "Space", "Window menu"),
        ([.control, .option], "Tab", "Switch apps, stays open"), ([.control, .option], "Forward Delete", "Security screen"),
    ]

    private static let common: [(Modifiers, String, String)] = [
        (.control, "C", "Copy"), (.control, "X", "Cut"), (.control, "V", "Paste"), (.control, "Z", "Undo"), (.control, "Y", "Redo"),
        (.control, "A", "Select all"), (.control, "S", "Save"), (.control, "F", "Find"), (.control, "P", "Print"), (.control, "O", "Open"),
        (.control, "N", "New"), (.control, "W", "Close tab or window"), (.control, "T", "New tab"), (.control, "B", "Bold"),
        (.control, "I", "Italic"), (.control, "U", "Underline"), (.control, "Tab", "Next tab"), ([.control, .shift], "Tab", "Previous tab"),
        ([], "F1", "Help"), ([], "F5", "Refresh"), ([], "F11", "Full screen"),
    ]

    public static let uses: [ShortcutUse] = {
        func make(_ list: [(Modifiers, String, String)], _ reach: ShortcutUse.Reach) -> [ShortcutUse] {
            list.map { ShortcutUse(Shortcut($0.0, $0.1)!, owner: owner, action: $0.2, reach: reach) }
        }
        let taskbar = (1...9).map { (Modifiers.command, String($0), "Open taskbar app \($0)") }
        let newWindow = (1...9).map { (Modifiers([.command, .shift]), String($0), "New window of taskbar app \($0)") }
        let office = ["W": "Word", "X": "Excel", "P": "PowerPoint", "O": "Outlook", "T": "Teams", "D": "OneDrive", "N": "OneNote", "L": "LinkedIn", "Y": "Viva Engage"]
            .sorted { $0.key < $1.key }.map { (Modifiers.all, $0.key, "Open " + $0.value) }
        return make(system + taskbar + newWindow + office, .everywhere) + make(common, .common)
    }()

    /// The ones worth putting on a mouse, in the order they're offered.
    public static let features: [ShortcutUse] = {
        let wanted = ["Switch apps", "Task View", "Show desktop", "File Explorer", "Lock the computer", "Screenshot of an area", "Clipboard history",
                      "Snap window left", "Snap window right", "Maximize window", "Move window to the left monitor", "Move window to the right monitor",
                      "Previous virtual desktop", "Next virtual desktop", "Close the window", "Task Manager", "Voice typing",
                      "Copy", "Cut", "Paste", "Undo", "Redo", "Select all", "Save", "Find", "Print"]
        return wanted.compactMap { name in uses.first { $0.action == name } }
    }()
}
