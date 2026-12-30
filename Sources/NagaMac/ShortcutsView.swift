import NagaCore
import SwiftUI

/// Every shortcut found on this Mac, with the ones on the mouse marked.
struct ShortcutsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var search = ""
    @State private var onlyMine = false

    private struct Row: Identifiable {
        let id: Int
        let use: ShortcutUse
        let buttons: String
        var keys: String { use.shortcut.display(on: use.owner == WindowsShortcuts.owner ? .windows : .mac) }
        var owner: String { use.owner }
        var action: String { use.action }
        var reach: String {
            switch use.reach { case .everywhere: "Everywhere"; case .inApp: "In that app"; case .common: "Most apps" }
        }
    }

    private var rows: [Row] {
        let present = Set(mouse.present)
        var mine: [Shortcut: [String]] = [:]
        for slot in mouse.buttons.keys.sorted(by: { ($0.layer.rawValue, $0.button.id) < ($1.layer.rawValue, $1.button.id) }) where present.contains(slot.button) {
            let action = mouse.assignment(slot), s: Shortcut
            switch action {
            case .device(.shortcut(let one)), .device(.doublePress(let one)): s = one
            default: continue
            }
            if slot.layer == .hypershift, mouse.assignment(ButtonSlot(slot.button, .normal)) == action { continue }
            mine[s, default: []].append(mouse.model.name(of: slot.button) + (slot.layer == .hypershift ? " + Hypershift" : ""))
        }
        return mouse.conflictIndex.uses.sorted { ($0.reach, $0.owner, $0.shortcut.display) < ($1.reach, $1.owner, $1.shortcut.display) }
            .enumerated().map { Row(id: $0.offset, use: $0.element, buttons: mine[$0.element.shortcut]?.joined(separator: ", ") ?? "") }
            .filter { r in
                (!onlyMine || !r.buttons.isEmpty)
                    && (search.isEmpty || [r.keys, r.owner, r.action, r.buttons].contains { $0.localizedCaseInsensitiveContains(search) })
            }
    }

    var body: some View {
        let rows = rows
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Picker("Show", selection: $onlyMine) {
                    Text("All").tag(false)
                    Text("On my mouse").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Text("\(rows.count) shortcuts").foregroundStyle(.secondary)
                InfoTip(mouse.platform == .mac ? "Some apps keep shortcuts where nothing else can read them, so one that's missing here may still be taken."
                        : "Windows shortcuts here are the ones built into Windows. This Mac can't see what other programs on a Windows computer use.")
                Spacer()
                if app.isScanning { ProgressView().controlSize(.small) }
                Menu("Check again") {
                    Button("Check again") { Task { await app.scan(deep: false) } }
                    Button("Check app menus too") {
                        if !app.hasAccessibility { app.askForAccessibility() }
                        Task { await app.scan(deep: true) }
                    }
                } primaryAction: { Task { await app.scan(deep: false) } }
                    .fixedSize().help("Checking app menus reads the menus of open apps. macOS asks for permission.")
            }
            .disabled(app.isScanning)
            .padding(.horizontal, 20).frame(height: 54)
            Divider()
            Table(rows) {
                TableColumn("Shortcut") { Text($0.keys).fontWeight(.medium) }.width(min: 90, ideal: 120)
                TableColumn("Used by", value: \.owner).width(min: 110, ideal: 150)
                TableColumn("For", value: \.action).width(min: 160, ideal: 260)
                TableColumn("Works", value: \.reach).width(min: 80, ideal: 90)
                TableColumn("On your mouse") { Text($0.buttons).foregroundStyle(.tint) }.width(min: 110, ideal: 150)
            }
        }
        .searchable(text: $search, prompt: "Shortcut, app or action")
    }
}
