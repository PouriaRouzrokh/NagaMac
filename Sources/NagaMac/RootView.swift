import NagaCore
import SwiftUI

enum Pane: String, CaseIterable, Identifiable {
    case buttons = "Buttons", pointer = "Pointer speed", wheel = "Scroll wheel", lights = "Lighting"
    case test = "Try your buttons", shortcuts = "Shortcut check", device = "Device"
    var id: Self { self }

    /// Pages whose settings belong to one profile.
    static let perProfile: [Pane] = [.buttons, .pointer, .wheel, .lights]
    static let general: [Pane] = [.test, .shortcuts, .device]

    var icon: String {
        switch self {
        case .buttons: "computermouse"
        case .pointer: "cursorarrow.motionlines"
        case .wheel: "arrow.up.and.down"
        case .lights: "lightbulb"
        case .test: "hand.tap"
        case .shortcuts: "command"
        case .device: "gearshape"
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        Group {
            if let mouse = app.mouse {
                MouseWindow().environmentObject(mouse).id(mouse.id)
            } else {
                ConnectionView().navigationTitle("Naga Mac")
            }
        }
        .onAppear { app.windowIsVisible = true }
        .onDisappear { app.windowIsVisible = false }
        .sheet(isPresented: $app.isWelcoming) { WelcomeView(startsAtButton: app.demoFirstButton).environmentObject(app) }
    }
}

/// Everything about the mouse on screen, with the list of pages beside it.
private struct MouseWindow: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var newName = ""

    /// Pages for things this mouse has.
    private var pages: [Pane] { Pane.perProfile.filter { $0 != .lights || !mouse.model.lights.isEmpty } }
    private var pane: Pane { app.pane.flatMap { (pages + Pane.general).contains($0) ? $0 : nil } ?? .buttons }

    var body: some View {
        let mice = app.shown
        NavigationSplitView {
            List(selection: Binding(get: { pane }, set: { app.pane = $0 })) {
                if mice.count > 1 { Section("Mice") { ForEach(mice) { MouseRow(mouse: $0) } } }
                if mouse.phase == .ready, mouse.hasProfiles {
                    Section("Profiles") {
                        ForEach(mouse.profiles, id: \.self) { ProfileRow(profile: $0) }
                        Button { app.isAddingProfile = true } label: { Label("New profile…", systemImage: "plus").foregroundStyle(.secondary) }
                            .buttonStyle(.plain).disabled(!mouse.canAddProfile)
                            .help(mouse.profiles.count < mouse.model.profileSlots ? "The mouse holds up to \(mouse.model.profileSlots) profiles" : "The mouse is full. It holds \(mouse.model.profileSlots) profiles.")
                    }
                }
                Section("Settings") { ForEach(pages) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
                Section(mice.count > 1 ? "This mouse" : "Mouse") { ForEach(Pane.general) { Label($0.rawValue, systemImage: $0.icon).tag($0) } }
            }
            .safeAreaInset(edge: .bottom) { if mice.count == 1 { MouseSummary(mouse: mouse).padding(.horizontal, 16).padding(.vertical, 12) } }
            .navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 260)
        } detail: {
            content
                .toolbar { if mouse.status != .idle { ToolbarItem(placement: .primaryAction) { StatusView(status: mouse.status) } } }
                .navigationTitle(pane.rawValue)
        }
        .sheet(isPresented: $app.isAddingProfile) { NewProfileSheet().environmentObject(app).environmentObject(mouse) }
        .onChange(of: app.renaming) { _, p in if let p { newName = mouse.name(of: p) } }
        .alert("Rename profile", isPresented: Binding(get: { app.renaming != nil }, set: { if !$0 { app.renaming = nil } })) {
            TextField("Name", text: $newName).onSubmit(rename)
            Button("Rename", action: rename)
            Button("Cancel", role: .cancel) {}
        }
    }

    private func rename() {
        if let p = app.renaming { mouse.rename(p, to: newName) }
        app.renaming = nil
    }

    @ViewBuilder private var content: some View {
        if mouse.phase == .ready, mouse.settings != nil {
            VStack(spacing: 0) {
                if Pane.perProfile.contains(pane) {
                    ProfileBar()
                    Divider()
                }
                switch pane {
                case .buttons: ButtonsView()
                case .pointer: PointerView()
                case .wheel: WheelView()
                case .lights: LightsView()
                case .test: TestView()
                case .shortcuts: ShortcutsView()
                case .device: DeviceView()
                }
            }
            // What's shown belongs to the old profile until the new one has been read.
            .disabled(mouse.next != nil)
        } else {
            ConnectionView()
        }
    }
}

/// A profile in the sidebar. Clicking it switches the mouse to it.
private struct ProfileRow: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    let profile: Int

    var body: some View {
        let isActive = profile == mouse.next ?? mouse.active, apps = mouse.apps(of: profile)
        Button { Task { await mouse.select(profile) } } label: {
            HStack(spacing: 8) {
                Image(systemName: mouse.platform(of: profile).icon).frame(width: 18)
                    .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                VStack(alignment: .leading, spacing: 1) {
                    Text(mouse.name(of: profile)).fontWeight(isActive ? .semibold : .regular)
                    Text(apps.isEmpty ? "All apps" : apps.count == 1 ? InstalledApp.name(apps[0]) : "\(apps.count) apps").font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 4)
                if isActive { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.tint) }
            }
            .padding(.vertical, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu { Button("Rename…") { app.renaming = profile } }
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// One of several mice in the sidebar.
private struct MouseRow: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var mouse: Mouse

    var body: some View {
        let isShown = app.mouse === mouse
        Button { app.choose(mouse) } label: {
            HStack(spacing: 8) {
                Image(systemName: isShown ? "computermouse.fill" : "computermouse").frame(width: 18)
                    .foregroundStyle(isShown ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                MouseSummary(mouse: mouse, isStrong: isShown)
            }
            .padding(.vertical, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isShown ? .isSelected : [])
    }
}

/// The mouse's name, how it's connected, and its battery.
private struct MouseSummary: View {
    @ObservedObject var mouse: Mouse
    var isStrong = true

    private func symbol(_ battery: Int, _ charging: Bool) -> String {
        if charging { return "battery.100percent.bolt" }
        return switch battery { case 88...: "battery.100percent"; case 63...: "battery.75percent"; case 38...: "battery.50percent"; case 13...: "battery.25percent"; default: "battery.0percent" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(mouse.name).font(.callout.weight(isStrong ? .medium : .regular))
            HStack(spacing: 4) {
                Text(mouse.phase == .asleep ? "Asleep" : mouse.link.isWireless ? "2.4 GHz" : "Cable")
                Spacer(minLength: 4)
                if mouse.phase == .ready, let info = mouse.info, let battery = info.battery {
                    HStack(spacing: 4) {
                        Text("\(battery)%").monospacedDigit()
                        Image(systemName: symbol(battery, info.charging))
                            .foregroundStyle(!info.charging && battery <= info.lowBatteryPercent ?? 15 ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    }
                    .contentShape(Rectangle())
                    .help(info.charging ? "Charging" : battery == 100 ? mouse.model.batteryNote ?? "Battery" : "Battery")
                }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

/// Shows that a change reached the mouse, then goes away.
private struct StatusView: View {
    let status: Mouse.Status

    var body: some View {
        Group {
            switch status {
            case .idle, .saving: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Saving…").foregroundStyle(.secondary) }
            case .saved: Label("Saved", systemImage: "checkmark").foregroundStyle(.secondary)
            case .failed(let why): Label(why, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(1).help(why)
            }
        }
        .labelStyle(.titleAndIcon).font(.callout).padding(.horizontal, 10)
    }
}
