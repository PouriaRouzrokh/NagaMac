import AppKit
import NagaCore
import SwiftUI
import UniformTypeIdentifiers

extension Platform {
    var icon: String {
        switch self {
        case .mac: "laptopcomputer"
        case .windows: "pc"
        case .both: "display.2"
        }
    }
}

struct PlatformPicker: View {
    @Binding var platform: Platform

    var body: some View {
        Picker("Use with", selection: $platform) { ForEach(Platform.allCases, id: \.self) { Text($0.name).tag($0) } }
            .pickerStyle(.segmented)
            .help("Decides the key names, the actions on offer and which shortcuts are checked. Profiles are kept in the mouse, so they work on a Windows computer with nothing installed.")
    }
}

/// Whether a profile is for every app on this Mac or only for some.
struct AppScope: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @Binding var apps: [String]
    /// The profile being changed, or nil for a new one.
    let profile: Int?
    @State private var onlySome: Bool
    @State private var remembered: [String] = []

    init(apps: Binding<[String]>, profile: Int?) {
        _apps = apps
        self.profile = profile
        _onlySome = State(initialValue: !apps.wrappedValue.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Use in", selection: Binding(get: { onlySome }, set: { some in
                onlySome = some
                if some { apps = remembered } else { remembered = apps; apps = [] }
            })) {
                Text("All apps").tag(false)
                Text("Only certain apps").tag(true)
            }
            .pickerStyle(.radioGroup).labelsHidden()
            if onlySome {
                VStack(spacing: 0) {
                    ForEach(apps, id: \.self) { id in
                        HStack(spacing: 8) {
                            AppIcon(id: id)
                            Text(InstalledApp.name(id)).lineLimit(1)
                            Spacer()
                            if profile == mouse.active, mouse.dropsAlt(in: id) { InfoTip(Citrix.altHelp).foregroundStyle(.orange) }
                            Button { apps.removeAll { $0 == id } } label: { Image(systemName: "minus.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove \(InstalledApp.name(id))").accessibilityLabel("Remove \(InstalledApp.name(id))")
                        }
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        Divider().padding(.leading, 38)
                    }
                    Menu {
                        ForEach(InstalledApp.running.filter { !apps.contains($0) }, id: \.self) { id in
                            Button { add(id) } label: { Label { Text(title(id)) } icon: { Image(nsImage: menuIcon(id)) } }
                        }
                        Divider()
                        Button("Choose from Applications…", action: choose)
                    } label: { Label("Add app", systemImage: "plus") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                }
                .background(.quaternary.opacity(0.4), in: .rect(cornerRadius: 8))
            }
            Text(onlySome ? "The mouse switches to this profile when one of these apps is in front, and back when you leave it. Keep Naga Mac open for this."
                 : "Stays on until you switch to another profile.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// An app can only have one profile, so say which one it would move from.
    private func title(_ id: String) -> String {
        if let other = mouse.record.appRules[id], other != profile { return "\(InstalledApp.name(id)) (now in \(mouse.name(of: other)))" }
        return InstalledApp.name(id)
    }

    private func menuIcon(_ id: String) -> NSImage {
        let icon = InstalledApp.icon(id).copy() as? NSImage ?? NSImage()
        icon.size = NSSize(width: 16, height: 16)
        return icon
    }

    private func add(_ id: String) {
        guard id != Bundle.main.bundleIdentifier, !apps.contains(id) else { return }
        apps = (apps + [id]).sorted(by: InstalledApp.byName)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(filePath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        panel.urls.compactMap { Bundle(url: $0)?.bundleIdentifier }.forEach(add)
    }
}

/// The profile on screen, what it's for, and where it's used.
struct ProfileBar: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var choosingApps = false
    @State private var confirming: Danger?

    private enum Danger { case reset, delete }

    var body: some View {
        let profile = mouse.active, apps = mouse.apps(of: profile)
        HStack(spacing: 12) {
            Text(mouse.name(of: profile)).font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.tail)
            Menu {
                if mouse.hasProfiles {
                    Button("Rename…") { app.renaming = profile }
                    Button("Duplicate…") { app.isAddingProfile = true }.disabled(!mouse.canAddProfile)
                    Divider()
                }
                Button("Reset to factory settings…") { confirming = .reset }
                if profile != 1 { Button("Delete…", role: .destructive) { confirming = .delete } }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
                .help(mouse.hasProfiles ? "Rename, duplicate, reset or delete" : "Reset").accessibilityLabel("Profile actions")
            Spacer(minLength: 16)
            PlatformPicker(platform: Binding(get: { mouse.platform }, set: { mouse.setPlatform($0, of: profile) })).fixedSize()
            if mouse.hasProfiles { appsButton(apps, profile) }
        }
        .padding(.horizontal, 20).frame(height: 54)
        .confirmationDialog(confirming == .delete ? "Delete \(mouse.name(of: profile))?" : "Reset \(mouse.name(of: profile))?",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } })) {
            if confirming == .delete {
                Button("Delete", role: .destructive) { Task { await mouse.delete(profile) } }
            } else {
                Button("Reset", role: .destructive) { Task { await mouse.resetActiveProfile() } }
            }
        } message: {
            Text(confirming == .delete ? "Its buttons and settings are removed from the mouse." : "Every button and setting in this profile goes back to how it came.")
        }
    }

    private func appsButton(_ apps: [String], _ profile: Int) -> some View {
        HStack(spacing: 12) {
            Text("in").foregroundStyle(.secondary)
            Button { choosingApps = true } label: {
                HStack(spacing: 5) {
                    if apps.isEmpty { Text("All apps") } else {
                        ForEach(apps.prefix(4), id: \.self) { AppIcon(id: $0, size: 16) }
                        Text(apps.count == 1 ? InstalledApp.name(apps[0]) : "\(apps.count) apps").lineLimit(1)
                    }
                    Image(systemName: "chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .help("Choose the apps this profile is for")
            .popover(isPresented: $choosingApps, arrowEdge: .bottom) {
                AppScope(apps: Binding(get: { mouse.apps(of: profile) }, set: { mouse.setApps($0, of: profile) }), profile: profile)
                    .padding(16).frame(width: 320)
            }
        }
    }
}

/// Asks what a new profile is for before making it.
struct NewProfileSheet: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var platform = Platform.mac
    @State private var apps: [String] = []
    @State private var copies = true
    @State private var converts = true
    @State private var isWorking = false

    /// Mac shortcuts would press the Windows key instead.
    private var canConvert: Bool { copies && platform == .windows && mouse.platform != .windows }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("New profile").font(.title2.weight(.semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 18) {
                GridRow {
                    label("Name")
                    TextField("Name", text: $name, prompt: Text("Work, Editing, Games…")).labelsHidden().textFieldStyle(.roundedBorder)
                }
                GridRow {
                    label("Use with")
                    PlatformPicker(platform: $platform).labelsHidden()
                }
                GridRow {
                    label("In")
                    AppScope(apps: $apps, profile: nil)
                }
                GridRow {
                    label("Start with")
                    Picker("Start with", selection: $copies) {
                        Text("A copy of \(mouse.name(of: mouse.active))").tag(true)
                        Text("Factory settings").tag(false)
                    }
                    .labelsHidden()
                }
                if canConvert {
                    GridRow {
                        Color.clear.frame(width: 1, height: 1)
                        Toggle("Change ⌘ to Ctrl on every button", isOn: $converts)
                    }
                }
            }
            HStack {
                if isWorking { ProgressView().controlSize(.small); Text("Saving to the mouse…").font(.callout).foregroundStyle(.secondary) }
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).disabled(isWorking)
                Button("Create") {
                    isWorking = true
                    Task {
                        await mouse.addProfile(named: name, for: platform, in: apps, copying: copies, converting: canConvert && converts)
                        dismiss()
                    }
                }
                .keyboardShortcut(.defaultAction).disabled(isWorking || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24).frame(width: 440)
        .interactiveDismissDisabled(isWorking)
        .onAppear { platform = mouse.platform }
    }

    private func label(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing) }
}
