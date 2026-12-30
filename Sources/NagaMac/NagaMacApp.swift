import AppKit
import NagaCore
import SwiftUI

@main struct NagaMacApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var app = AppModel.shared

    var body: some Scene {
        Window("Naga Mac", id: "main") {
            RootView().environmentObject(app).frame(minWidth: 1080, minHeight: 600)
        }
        .defaultSize(width: 1200, height: 790)
        .commands {
            CommandGroup(replacing: .appInfo) { Button("About Naga Mac", action: showAbout) }
            CommandGroup(replacing: .newItem) { Button("New Profile…") { app.isAddingProfile = true }.keyboardShortcut("n").disabled(app.mouse?.canAddProfile != true) }
            CommandGroup(replacing: .help) {
                Button("Getting Started") { app.isWelcoming = true }
                Link("Naga Mac on GitHub", destination: Links.home)
                Link("New Versions", destination: Links.home.appending(path: "releases"))
                Link("Report a Problem", destination: Links.home.appending(path: "issues"))
            }
        }

        MenuBarExtra {
            MenuContent().environmentObject(app)
        } label: {
            Image(systemName: "computermouse.fill")
        }
    }
}

@MainActor private func showAbout() {
    let credits = NSAttributedString(string: "An independent app for Razer Naga mice.\nNot made or endorsed by Razer.",
                                     attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
    NSApp.activate()
    NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppModel.shared.start()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ app: NSApplication) -> Bool { false }
}

/// The project's pages on GitHub.
enum Links {
    static let home = URL(string: "https://github.com/PouriaRouzrokh/NagaMac")!

    /// A new issue with the mouse's name filled in.
    static func report(_ mouse: String) -> URL {
        home.appending(path: "issues/new").appending(queryItems: [URLQueryItem(name: "template", value: "mouse.yml"), URLQueryItem(name: "title", value: mouse), URLQueryItem(name: "mouse", value: mouse)])
    }
}

private struct MenuContent: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        let mice = app.shown
        if mice.isEmpty { Text("No mouse connected") }
        ForEach(mice) { mouse in
            if mice.count > 1 { Menu(mouse.name) { MouseMenu(mouse: mouse) } } else { MouseMenu(mouse: mouse) }
        }
        Divider()
        Button("Open Naga Mac") {
            openWindow(id: "main")
            NSApp.activate()
        }
        Button("Quit Naga Mac") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

/// The settings people change most, for one mouse.
private struct MouseMenu: View {
    @ObservedObject var mouse: Mouse

    var body: some View {
        if mouse.phase == .ready, let s = mouse.settings {
            if let battery = mouse.info?.battery {
                Text("Battery \(battery)%\(mouse.info?.charging == true ? ", charging" : "")")
                Divider()
            }
            if mouse.hasProfiles {
                Picker("Profile", selection: Binding(get: { mouse.next ?? mouse.active }, set: { p in Task { await mouse.select(p) } })) {
                    ForEach(mouse.profiles, id: \.self) { Text(mouse.name(of: $0)).tag($0) }
                }
                .pickerStyle(.inline)
            }
            Picker("DPI", selection: Binding(get: { s.stages.active }, set: { n in
                var new = s.stages
                new.active = n
                mouse.setStages(new)
            })) {
                ForEach(Array(s.stages.values.enumerated().reversed()), id: \.offset) { i, dpi in Text("\(dpi.formatted()) DPI").tag(i + 1) }
            }
            if let mode = s.wheelMode {
                Picker("Wheel", selection: Binding(get: { mode }, set: { mouse.setWheelMode($0) })) {
                    ForEach(WheelMode.allCases, id: \.self) { Text($0.name).tag($0) }
                }
            }
        } else {
            Text(mouse.phase == .reading ? "Reading the mouse…" : "\(mouse.name) is asleep")
        }
    }
}
