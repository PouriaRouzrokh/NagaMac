import AppKit
import NagaCore
import SwiftUI
import UniformTypeIdentifiers

private enum Kind: String, CaseIterable {
    case shortcut = "Keyboard shortcut", feature = "Mac feature", windowsFeature = "Windows feature", openApp = "Open an app", openLink = "Open a website or folder"
    case typeText = "Type text", runShortcut = "Run a shortcut from Shortcuts", click = "Mouse click or scroll", media = "Media key"
    case dpi = "Pointer speed", wheel = "Next wheel mode", profile = "Switch profile", hypershift = "Hypershift (hold)"
    case off = "Do nothing", other = "Set by other software"

    /// The order in the menu, with a line between groups.
    static let groups: [[Kind]] = [[.shortcut, .feature, .windowsFeature], [.openApp, .openLink, .typeText, .runShortcut], [.click, .media],
                                   [.dpi, .wheel, .profile, .hypershift], [.off, .other]]

    /// Mac-only actions need this app, so they're not offered on a Windows profile. Others depend on the mouse.
    func isOffered(on platform: Platform, _ model: MouseModel) -> Bool {
        switch self {
        case .wheel: model.wheelAction != nil
        case .hypershift: model.hasHypershift
        case .profile: model.profileSlots > 1
        case .feature, .openApp, .openLink, .typeText, .runShortcut: platform != .windows
        case .windowsFeature: platform != .mac
        case .other: false
        default: true
        }
    }
}

/// The panel that changes one button.
struct ActionEditor: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    let slot: ButtonSlot

    @State private var kind = Kind.shortcut
    @State private var draft: Assignment?
    @State private var text = ""
    @State private var sniperDPI = 400
    @State private var shortcutNames: [String] = []

    private var current: Assignment { mouse.assignment(slot) }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(mouse.model.name(of: slot.button)).font(.title3.weight(.semibold))
                        Text(slot.layer == .hypershift ? "While Hypershift is held: \(mouse.title(current))" : mouse.title(current)).font(.callout).foregroundStyle(.secondary)
                    }
                    if slot.button.isLocked {
                        Text("Left click can't be changed, so you can always use your Mac.").foregroundStyle(.secondary)
                    } else {
                        Picker("Action", selection: $kind) {
                            ForEach(Array(Kind.groups.enumerated()), id: \.offset) { i, group in
                                if i > 0 { Divider() }
                                ForEach(group.filter { $0.isOffered(on: mouse.platform, mouse.model) || $0 == kind }, id: \.self) { Text($0.rawValue).tag($0) }
                            }
                        }
                        .labelsHidden()
                        editor
                        if !kind.isOffered(on: mouse.platform, mouse.model), kind != .other {
                            Label("This needs Naga Mac, so it does nothing on a Windows computer.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                        }
                        if case .device(let action) = draft { ConflictView(action: action, slot: slot) { draft = .device($0) } }
                        if slot.layer == .normal, slot.button == .ringFinger, draft != nil, draft != .device(.hypershift) {
                            Label("Hypershift will have no button. You can put it on another one.", systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !slot.button.isLocked {
                Divider()
                HStack {
                    Button("Reset") { Task { await mouse.resetButton(slot); load() } }.disabled(mouse.isFactory(slot)).help("Back to how it came from the factory")
                    Spacer()
                    Button("Assign") { if let draft { Task { await mouse.assign(draft, to: slot) } } }
                        .buttonStyle(.borderedProminent)
                        .disabled(draft == nil || draft == current || mouse.status == .saving)
                }
                .controlSize(.large)
                .padding(.horizontal, 20).padding(.vertical, 14)
            }
        }
        .background(.background.secondary)
        .onAppear(perform: load)
        // Follow changes made elsewhere, unless something else has been picked here.
        .onChange(of: current) { old, _ in if draft == old { load() } }
        .onChange(of: kind) { old, new in if old != new { startDraft(new) } }
    }

    @ViewBuilder private var editor: some View {
        switch kind {
        case .shortcut:
            ShortcutRecorder(platform: mouse.platform, allowsDouble: mouse.model.hasDoublePress, action: Binding(get: {
                switch draft { case .device(.shortcut(let s)): .shortcut(s); case .device(.doublePress(let s)): .doublePress(s); default: nil }
            }, set: { draft = $0.map(Assignment.device) }))
        case .feature:
            choices(MacFeature.all.map { f in (f.name, f.shortcut.map { Assignment.device(.shortcut($0)) }) })
        case .windowsFeature:
            choices(WindowsShortcuts.features.map { ($0.action, .device(.shortcut($0.shortcut))) })
        case .openApp:
            HStack {
                if case .mac(.openApp(let path)) = draft {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 24, height: 24)
                    Text(FileManager.default.displayName(atPath: path))
                }
                Button("Choose app…", action: chooseApp)
            }
            macNote
        case .openLink:
            TextField("Link or folder", text: $text, prompt: Text("example.com or ~/Documents"))
                .onChange(of: text) { draft = MacAction.url(for: text) == nil ? nil : .mac(.openLink(text.trimmingCharacters(in: .whitespacesAndNewlines))) }
            Button("Choose folder or file…", action: chooseFile)
            macNote
        case .typeText:
            TextEditor(text: $text).font(.body).frame(height: 90)
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
                .onChange(of: text) { draft = text.isEmpty ? nil : .mac(.typeText(text)) }
            Text("Don't store passwords here. The text is saved unencrypted.").font(.caption).foregroundStyle(.secondary)
            if !app.hasAccessibility {
                Text("Typing text needs Accessibility permission.").font(.callout)
                Button("Allow…") { app.askForAccessibility() }
            }
            macNote
        case .runShortcut:
            if shortcutNames.isEmpty { Text("No shortcuts found in the Shortcuts app.").foregroundStyle(.secondary) }
            choices(shortcutNames.map { ($0, .mac(.runShortcut(name: $0))) })
                .task { shortcutNames = await Self.shortcutNames() }
            macNote
        case .click:
            choices(MouseFunction.allCases.map { ($0.name, .device(.mouse($0))) } + [("Double click", .device(.doubleClick))])
        case .media:
            choices(MediaKey.allCases.map { ($0.name, .device(.media($0))) })
        case .dpi:
            let stages = mouse.settings?.stages.values ?? []
            choices([("Next DPI stage up", .device(.dpiUp)), ("Next DPI stage down", .device(.dpiDown)), ("Cycle through DPI stages", .device(.dpiCycle))]
                + stages.enumerated().reversed().map { ("Go to stage \(stages.count - $0.offset) (\($0.element.formatted()) DPI)", .device(.dpiStage($0.offset + 1))) }
                + [("Sniper: slow while held", .device(.sniper(sniperDPI)))])
            if case .device(.sniper) = draft {
                DPIField(title: "Sniper DPI", maxDPI: mouse.model.maxDPI, value: $sniperDPI).onChange(of: sniperDPI) { draft = .device(.sniper(sniperDPI)) }
            }
        case .profile:
            choices([("Next profile", .device(.nextProfile))] + mouse.profiles.map { (mouse.name(of: $0), .device(.profile($0))) })
        case .wheel: Text(mouse.model.hasWheelModes ? "Steps through tactile, free spin and precision tactile." : "Steps through the wheel settings kept in the mouse.").foregroundStyle(.secondary)
        case .hypershift: Text("Hold it to use the second set of actions on every other button.").foregroundStyle(.secondary)
        case .off: Text("The button is switched off.").foregroundStyle(.secondary)
        case .other: Text("This action was set elsewhere. It stays as it is unless you choose something else.").foregroundStyle(.secondary)
        }
    }

    private var macNote: some View {
        Text("Keep Naga Mac open for this. It can stay in the menu bar.").font(.caption).foregroundStyle(.secondary)
    }

    private func choices(_ items: [(String, Assignment?)]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items, id: \.0) { name, value in
                Button { draft = value } label: {
                    HStack {
                        Image(systemName: isChosen(value) ? "largecircle.fill.circle" : "circle").foregroundStyle(isChosen(value) ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                        Text(name)
                        Spacer()
                        if kind == .windowsFeature, case .device(let a) = value { Text(a.name(on: .windows)).foregroundStyle(.secondary) }
                        if kind == .feature { Text(value?.name(on: .mac, stages: nil) ?? "Off in System Settings").foregroundStyle(.secondary) }
                    }
                    .padding(.vertical, 3).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(value == nil)
            }
        }
    }

    private func isChosen(_ value: Assignment?) -> Bool {
        guard let value, let draft else { return false }
        if case .device(.sniper) = value, case .device(.sniper) = draft { return true }
        return value == draft
    }

    /// Shows the button's present action.
    private func load() {
        let now = current
        text = ""
        switch now {
        case .device(let a):
            switch a {
            case .shortcut, .doublePress: kind = .shortcut
            case .mouse, .doubleClick: kind = .click
            case .media: kind = .media
            case .dpiUp, .dpiDown, .dpiCycle, .dpiStage: kind = .dpi
            case .sniper(let dpi): kind = .dpi; sniperDPI = dpi
            case .nextWheelMode, .nextWheelStage: kind = .wheel
            case .hypershift: kind = .hypershift
            case .nextProfile, .profile: kind = .profile
            case .off: kind = .off
            case .other: kind = .other
            }
        case .mac(let a):
            switch a {
            case .openApp: kind = .openApp
            case .openLink(let l): kind = .openLink; text = l
            case .typeText(let t): kind = .typeText; text = t
            case .runShortcut: kind = .runShortcut
            }
        }
        draft = now
    }

    private func startDraft(_ kind: Kind) {
        if let draft, matches(draft, kind) { return }
        text = ""
        switch kind {
        case .wheel: draft = mouse.model.wheelAction.map(Assignment.device)
        case .hypershift: draft = .device(.hypershift)
        case .off: draft = .device(.off)
        default: draft = nil
        }
    }

    private func matches(_ a: Assignment, _ kind: Kind) -> Bool {
        switch (a, kind) {
        case (.device(.shortcut), .shortcut), (.device(.doublePress), .shortcut), (.device(.shortcut), .feature), (.device(.shortcut), .windowsFeature), (.device(.mouse), .click), (.device(.doubleClick), .click),
             (.device(.media), .media), (.device(.nextWheelMode), .wheel), (.device(.nextWheelStage), .wheel), (.device(.hypershift), .hypershift), (.device(.off), .off),
             (.device(.nextProfile), .profile), (.device(.profile), .profile), (.device(.other), .other), (.mac(.openApp), .openApp),
             (.mac(.openLink), .openLink), (.mac(.typeText), .typeText), (.mac(.runShortcut), .runShortcut),
             (.device(.dpiUp), .dpi), (.device(.dpiDown), .dpi), (.device(.dpiCycle), .dpi), (.device(.dpiStage), .dpi), (.device(.sniper), .dpi): true
        default: false
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        if panel.runModal() == .OK, let url = panel.url { draft = .mac(.openApp(path: url.path)) }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        if panel.runModal() == .OK, let url = panel.url { text = url.path }
    }

    private static func shortcutNames() async -> [String] {
        await Task.detached {
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: "/usr/bin/shortcuts")
            process.arguments = ["list"]
            process.standardOutput = pipe
            guard (try? process.run()) != nil else { return [] }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            return Array(Set(String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init))).sorted()
        }.value
    }
}

/// macOS features by the shortcut the user has for them now.
private struct MacFeature {
    let name: String
    let shortcut: Shortcut?

    static var all: [MacFeature] {
        let system: [(String, Int)] = [
            ("Mission Control", 32), ("Windows of this app", 33), ("Show desktop", 36), ("Desktop to the left", 79), ("Desktop to the right", 81),
            ("Spotlight", 64), ("Screenshot of an area", 30), ("Area to clipboard", 31), ("Screenshot tools", 184), ("Next window in app", 27),
        ]
        return system.map { MacFeature(name: $0.0, shortcut: ShortcutScanner.currentShortcut(systemID: $0.1)) }
            + [MacFeature(name: "Lock screen", shortcut: Shortcut([.control, .command], "Q")), MacFeature(name: "Force Quit", shortcut: Shortcut([.option, .command], "Esc"))]
    }
}

/// Says what already uses a shortcut, before it's assigned.
private struct ConflictView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    let action: ButtonAction
    let slot: ButtonSlot
    let use: (ButtonAction) -> Void

    var body: some View {
        switch action {
        case .shortcut(let s): report(s, isDouble: false)
        case .doublePress(let s): report(s, isDouble: true)
        default: EmptyView()
        }
    }

    private func report(_ shortcut: Shortcut, isDouble: Bool) -> some View {
        let platform = mouse.platform, index = mouse.conflictIndex, name = shortcut.display(on: platform)
        let isModifiers = shortcut.usage == 0
        let uses = index.uses(of: shortcut)
        let global = uses.filter { $0.reach == .everywhere }
        let inApp = uses.filter { $0.reach == .inApp }
        let common = uses.filter { $0.reach == .common }
        let others = mouse.buttons(doing: action, except: slot)
        let hiddenOwner = mouse.checksMac && global.isEmpty && ShortcutScanner.isClaimed(shortcut)
        let listeners = mouse.checksMac ? app.modifierListeners.filter { shortcut.modifiers.contains($0.modifier) } : []

        return VStack(alignment: .leading, spacing: 12) {
            if mouse.sendsPlainAlt(.device(action)), mouse.record.appRules[Citrix.viewerID] == mouse.active, app.citrixDropsAlt {
                row("exclamationmark.triangle.fill", .orange, "Citrix Viewer ignores Alt", Citrix.altHelp)
            }
            ForEach(global, id: \.self) { u in
                row("exclamationmark.triangle.fill", .orange, "\(u.owner) already uses \(name)", "\(u.action). Pressing this button will trigger it\(isDouble ? " twice" : ""), in any app.")
            }
            if hiddenOwner { row("exclamationmark.triangle.fill", .orange, "Another app has claimed \(name)", "macOS doesn't say which one.") }
            if !inApp.isEmpty {
                row("app.badge", .yellow, "Used in \(Set(inApp.map(\.owner)).count == 1 ? inApp[0].owner : "\(Set(inApp.map(\.owner)).count) open apps")",
                    inApp.prefix(5).map { "\($0.owner): \($0.action)" }.joined(separator: "\n"))
            } else {
                ForEach(common, id: \.self) { row("info.circle.fill", .blue, "Most apps use this for \($0.action)", "Fine if that's what you want the button to do.") }
            }
            if !others.isEmpty {
                row("computermouse.fill", .blue, "Also on \(others.map(mouse.model.name).joined(separator: ", "))", "Both buttons will do the same thing.")
            }
            ForEach(listeners, id: \.owner) { l in
                row("info.circle.fill", .blue, "\(l.owner) also listens for \(l.modifier.symbols) on its own", shortcut == Shortcut(l.modifier, usage: 0) ? "This button will trigger it\(isDouble ? " twice" : ""). Fine if that's what you want."
                    : "If it reacts when you press this button, choose a shortcut without \(l.modifier.symbols).")
            }
            if mouse.checksMac, app.index.uses.isEmpty {
                Text("Checking for other uses…").font(.callout).foregroundStyle(.secondary)
            } else if isModifiers, listeners.isEmpty, others.isEmpty {
                row("info.circle.fill", .blue, "No app found that listens for \(name)", "Apps rarely list \(isDouble ? "double presses" : "keys on their own"), so one may still react to it.")
            } else if platform == .windows, uses.isEmpty, !hiddenOwner, others.isEmpty {
                row("checkmark.circle.fill", .green, "Windows doesn't use it", "This Mac can't see the programs on the Windows computer, so check there too.")
            } else if uses.isEmpty, !hiddenOwner, others.isEmpty, !isModifiers {
                row("checkmark.circle.fill", .green, "No other use found", app.didDeepCheck ? "In macOS, app settings and the menus of open apps." : "In macOS and app settings.")
            }
            HStack(spacing: 14) {
                if !global.isEmpty || hiddenOwner || !inApp.isEmpty {
                    Button("Suggest a free one") {
                        let taken = Set(mouse.buttons.values.compactMap { b -> Shortcut? in if case .shortcut(let s) = ButtonAction(bytes: b) { s } else { nil } })
                        if let free = index.firstFree(excluding: taken) { use(isDouble ? .doublePress(free) : .shortcut(free)) }
                    }
                }
                if platform != .windows, !isModifiers, !app.didDeepCheck {
                    Button(app.isScanning ? "Checking…" : "Check app menus too") {
                        if !app.hasAccessibility { app.askForAccessibility() }
                        Task { await app.scan(deep: true) }
                    }
                    .disabled(app.isScanning)
                    .help("Reads the menus of open apps. macOS asks for Accessibility permission.")
                }
            }
            .buttonStyle(.link).font(.callout).padding(.leading, 26)
        }
    }

    private func row(_ icon: String, _ color: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: icon).foregroundStyle(color).frame(width: 18)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
