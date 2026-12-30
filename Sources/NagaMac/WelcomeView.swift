import NagaCore
import SwiftUI

/// What to show in place of the settings while there's no mouse to change.
struct ConnectionView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        if let mouse = app.mouse {
            if mouse.phase == .asleep {
                message("\(mouse.name) is asleep", "moon.zzz", "Move it or click a button to wake it.")
            } else {
                ProgressView("Reading the mouse…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if !app.hasLooked {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let model = app.bluetooth.first {
            message("\(model.name) is on Bluetooth", "cable.connector",
                    "Your buttons still work, because they're stored in the mouse. To change them, plug in the cable or use the 2.4 GHz dongle.")
        } else if let other = app.unsupported.first {
            message("\(other.name) isn't supported yet", "computermouse", "Naga Mac works with the \(supported). You can ask for this mouse on GitHub. Only its name is filled in for you.") {
                Link("Ask for this mouse", destination: Links.report(other.name)).buttonStyle(.borderedProminent).controlSize(.large)
            }
        } else {
            message("Connect your mouse", "computermouse", "Plug in its cable, or plug in the dongle and set the switch under the mouse to 2.4 GHz.") {
                Text("Works with the \(supported)").font(.callout).foregroundStyle(.tertiary)
            }
        }
    }

    private var supported: String { "Razer " + MouseModel.all.map(\.name).formatted(.list(type: .and)) }

    private func message(_ title: String, _ icon: String, _ text: String, @ViewBuilder extra: () -> some View = { EmptyView() }) -> some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40, weight: .light)).foregroundStyle(.tint).padding(.bottom, 6).accessibilityHidden(true)
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary)
            extra().padding(.top, 8)
        }
        .multilineTextAlignment(.center).frame(maxWidth: 420)
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The first-time guide. It finds the mouse and sets one button.
struct WelcomeView: View {
    @EnvironmentObject private var app: AppModel
    @State private var isSettingButton: Bool

    /// "startsAtButton" lets the demo take a picture of the second step.
    init(startsAtButton: Bool = false) { _isSettingButton = State(initialValue: startsAtButton) }

    var body: some View {
        Group {
            if isSettingButton, let mouse = app.mouse, mouse.phase == .ready {
                FirstButton().environmentObject(mouse)
            } else {
                VStack(spacing: 0) {
                    if let mouse = app.mouse { Found(mouse: mouse) { isSettingButton = true } } else {
                        WelcomeTitle()
                        ConnectionView()
                        HStack { Button("Skip", action: app.finishWelcome).keyboardShortcut(.cancelAction); Spacer() }.controlSize(.large).padding(20)
                    }
                }
            }
        }
        .frame(width: 580, height: 500)
        .interactiveDismissDisabled()
    }
}

private struct WelcomeTitle: View {
    var body: some View {
        VStack(spacing: 6) {
            Text("Welcome to Naga Mac").font(.title.weight(.semibold))
            Text("Set up your Razer Naga without Windows.").foregroundStyle(.secondary)
        }
        .padding(.top, 36)
    }
}

/// The mouse was recognized.
private struct Found: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var mouse: Mouse
    let next: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if mouse.phase == .ready {
                Spacer()
                HStack(spacing: 44) {
                    MouseDrawing(model: mouse.model, plate: mouse.plate ?? .none)
                        .frame(width: MouseDrawing.size.width, height: MouseDrawing.size.height).allowsHitTesting(false).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(mouse.model.name).font(.title.weight(.semibold))
                        Text("Changes are stored in the mouse, so they work on any computer you plug it into.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        if mouse.info?.plate == nil { PlatePicker(mouse: mouse).padding(.top, 6) }
                    }
                    .frame(width: 230, alignment: .leading)
                }
                Spacer()
            } else {
                WelcomeTitle()
                ConnectionView()
            }
            HStack {
                Button("Skip", action: app.finishWelcome).keyboardShortcut(.cancelAction)
                Spacer()
                Button("Set your first button", action: next).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(mouse.phase != .ready || mouse.plateButtons.isEmpty)
            }
            .controlSize(.large).padding(20)
        }
    }
}

/// Picks a side button and gives it something useful to do.
private struct FirstButton: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var button = MouseButton(id: 0x40)!
    @State private var choice: Int?
    @State private var isDone = false

    private static let ideas: [(name: String, icon: String, action: ButtonAction)] = [
        ("Copy", "doc.on.doc", .shortcut(Shortcut(.command, "C")!)), ("Paste", "doc.on.clipboard", .shortcut(Shortcut(.command, "V")!)),
        ("Undo", "arrow.uturn.backward", .shortcut(Shortcut(.command, "Z")!)), ("Mission Control", "rectangle.3.group", .shortcut(Shortcut(.control, "↑")!)),
        ("Take a screenshot", "camera.viewfinder", .shortcut(Shortcut([.command, .shift], "4")!)), ("Play or pause", "playpause", .media(.playPause)),
    ]

    var body: some View {
        VStack(spacing: 0) {
            Text(isDone ? "Press the button to try it" : "Set your first button").font(.title2.weight(.semibold)).padding(.top, 28)
            Spacer(minLength: 12)
            HStack(alignment: .center, spacing: 40) {
                MouseDrawing(model: mouse.model, plate: mouse.plate ?? .none, lit: [button], select: { b in
                    if mouse.plateButtons.contains(b) { (button, isDone) = (b, false) }
                })
                .frame(width: MouseDrawing.size.width, height: MouseDrawing.size.height)
                VStack(alignment: .leading, spacing: 12) {
                    Picker("Button", selection: Binding(get: { button }, set: { (button, isDone) = ($0, false) })) {
                        ForEach(mouse.plateButtons) { Text(mouse.model.name(of: $0)).tag($0) }
                    }
                    VStack(spacing: 6) { ForEach(Self.ideas.indices, id: \.self, content: idea) }
                    if case .failed(let why) = mouse.status { Text(why).font(.callout).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(width: 236)
            }
            Spacer(minLength: 12)
            HStack {
                Text("You can record any shortcut later, on the Buttons page.").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("Done", action: app.finishWelcome).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
            .controlSize(.large).padding(20)
        }
        .onAppear { button = mouse.plateButtons.first ?? button }
    }

    private func idea(_ i: Int) -> some View {
        let isSet = isDone && choice == i
        return Button {
            Task {
                choice = i
                await mouse.assign(.device(Self.ideas[i].action), to: ButtonSlot(button, .normal))
                isDone = mouse.assignment(ButtonSlot(button, .normal)) == .device(Self.ideas[i].action)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: Self.ideas[i].icon).frame(width: 20).foregroundStyle(.secondary)
                Text(Self.ideas[i].name)
                Spacer()
                if isSet { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(isSet ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(0.4)), in: .rect(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(mouse.status == .saving)
        .accessibilityAddTraits(isSet ? .isSelected : [])
    }
}
