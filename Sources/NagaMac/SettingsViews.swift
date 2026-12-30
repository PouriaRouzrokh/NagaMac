import NagaCore
import SwiftUI

/// A DPI value set by typing or by slider. The slider is logarithmic, so low speeds are easy to hit.
struct DPIField: View {
    let title: String
    let maxDPI: Int
    @Binding var value: Int
    @State private var typed = ""
    @State private var sliding: Double?
    @FocusState private var focused: Bool

    private var range: ClosedRange<Double> { log(Double(DPIStages.minimum))...log(Double(maxDPI)) }
    private static func round(_ x: Double) -> Int { Int((exp(x) / 50).rounded()) * 50 }

    var body: some View {
        HStack {
            Text(title).monospacedDigit().lineLimit(1)
            TextField(title, text: $typed, prompt: Text("DPI")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 76)
                .multilineTextAlignment(.trailing).monospacedDigit().focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, now in if !now { commit() } }
                .help("Type a DPI from 100 to \(maxDPI.formatted()), then press Return")
            Button("Set", action: commit).opacity(canSet ? 1 : 0).disabled(!canSet)
            Slider(value: Binding(get: { sliding ?? log(Double(value)) }, set: { sliding = $0; typed = String(Self.round($0)) }), in: range) { editing in
                if !editing, let s = sliding { value = min(max(Self.round(s), DPIStages.minimum), maxDPI); sliding = nil; typed = String(value) }
            }
            .frame(minWidth: 80)
        }
        .onAppear { typed = String(value) }
        .onChange(of: value) { typed = String(value) }
    }

    private var canSet: Bool { sliding == nil && entered != nil && entered != value }

    /// The typed number, moved into the range the mouse accepts. Separators such as 12,000 are fine.
    private var entered: Int? {
        Int(typed.filter { $0.isASCII && $0.isNumber }).map { min(max($0, DPIStages.minimum), maxDPI) }
    }

    private func commit() {
        if let entered, entered != value { value = entered }
        typed = String(value)
    }
}

/// A percentage or number that is stored when the slider is let go.
private struct CommitSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    var step = 1.0
    let label: (Double) -> String
    let commit: (Double) -> Void
    @State private var sliding: Double?

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { sliding ?? value }, set: { sliding = $0 }), in: range) { editing in
                    if !editing, let s = sliding { commit((s / step).rounded() * step); sliding = nil }
                }
                .frame(width: 240)
                Text(label(((sliding ?? value) / step).rounded() * step)).monospacedDigit().frame(width: 64, alignment: .trailing)
            }
        }
    }
}

struct PointerView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var hovered: Int?

    var body: some View {
        if let s = mouse.settings {
            Form {
                Section {
                    ForEach(Array(s.stages.values.enumerated().reversed()), id: \.offset) { i, dpi in
                        let number = s.stages.values.count - i, isActive = s.stages.active == i + 1
                        HStack(spacing: 10) {
                            Button { store { $0.active = i + 1 } } label: {
                                Image(systemName: isActive ? "largecircle.fill.circle" : "circle").foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                            }
                            .buttonStyle(.plain).help(isActive ? "In use now" : "Use this speed").accessibilityLabel("Use stage \(number)")
                            DPIField(title: "Stage \(number)", maxDPI: mouse.model.maxDPI, value: Binding(get: { dpi }, set: { v in store { $0.values[i] = v } }))
                            Button { store { $0.values.remove(at: i); $0.active = min($0.active > i + 1 ? $0.active - 1 : $0.active, $0.values.count) } } label: { Image(systemName: "minus.circle.fill") }
                                .buttonStyle(.plain).foregroundStyle(.tertiary).help("Remove this stage").accessibilityLabel("Remove stage \(number)")
                                .opacity(hovered == i && s.stages.values.count > 1 ? 1 : 0).disabled(s.stages.values.count == 1)
                        }
                        .onHover { hovered = $0 ? i : (hovered == i ? nil : hovered) }
                    }
                } header: {
                    HStack {
                        SectionTitle("DPI stages", info: "The speeds that DPI buttons step through. They stay sorted with the fastest first, so DPI up is always faster. For a slow speed only while a button is held, set a button to Pointer speed, then Sniper.")
                        Spacer()
                        Menu {
                            Button("Add stage") { store { $0.values.append(min(($0.values.last ?? 0) * 2, mouse.model.maxDPI)) } }.disabled(s.stages.values.count == DPIStages.maxCount)
                            Divider()
                            Button("Use my default stages") { store { $0 = app.defaultStages.limited(to: mouse.model.maxDPI) } }.disabled(s.stages == app.defaultStages)
                            Button("Make these my default") { app.defaultStages = s.stages }.disabled(s.stages == app.defaultStages)
                        } label: { Image(systemName: "ellipsis.circle") }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("Add a stage or change the defaults").accessibilityLabel("DPI stage actions")
                    }
                }
                Section {
                    Toggle("Use a separate pointer speed for this mouse", isOn: $mouse.speed.ownPointerSpeed)
                    if mouse.speed.ownPointerSpeed {
                        Toggle("Turn off pointer acceleration", isOn: $mouse.speed.linearPointer)
                        if !mouse.speed.linearPointer {
                            CommitSlider(title: "Tracking speed", value: mouse.speed.pointerSpeed, range: 0...3, step: 0.05, label: { String(format: "%.2f", $0) }) { mouse.speed.pointerSpeed = $0 }
                        }
                    }
                } header: { SectionTitle("On this Mac", info: "Applies to every profile. Your trackpad and other mice keep the speed from System Settings. Keep Naga Mac open for this.") }
            }
            .formStyle(.grouped)
        }
    }

    private func store(_ edit: (inout DPIStages) -> Void) {
        guard var new = mouse.settings?.stages else { return }
        edit(&new)
        new = new.sorted
        mouse.setStages(new)
    }
}

struct WheelView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse

    var body: some View {
        if let s = mouse.settings {
            Form {
                if let mode = s.wheelMode, let cycle = s.wheelCycle {
                    Section {
                        Picker("Wheel feel", selection: Binding(get: { mode }, set: { mouse.setWheelMode($0) })) {
                            ForEach(WheelMode.allCases, id: \.self) { Text($0.name).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        LabeledContent("Scroll mode button steps through") {
                            HStack(spacing: 14) {
                                ForEach(WheelMode.allCases, id: \.self) { mode in
                                    Toggle(mode.name, isOn: Binding(get: { cycle.contains(mode) }, set: { on in
                                        let new = on ? cycle.union([mode]) : cycle.subtracting([mode])
                                        mouse.change(\.wheelCycle, to: new) { if let modes = $1 { try $0.setWheelCycle(modes, profile: $2) } }
                                    }))
                                    .disabled(cycle == [mode])
                                }
                            }
                        }
                    } header: { SectionTitle("Feel", info: "Tactile has firm steps, precision tactile has smaller ones, and free spin has none.") }
                }
                if s.smartReel != nil || s.scrollAcceleration != nil {
                    Section("In the mouse") {
                        if let on = s.smartReel {
                            Toggle(isOn: Binding(get: { on }, set: { mouse.change(\.smartReel, to: $0) { if let on = $1 { try $0.setSmartReel(on, profile: $2) } } })) {
                                Text("Smart Reel")
                                Text("Switches to free spin when you flick the wheel quickly.")
                            }
                        }
                        if let on = s.scrollAcceleration {
                            Toggle(isOn: Binding(get: { on }, set: { mouse.change(\.scrollAcceleration, to: $0) { if let on = $1 { try $0.setScrollAcceleration(on, profile: $2) } } })) {
                                Text("Scroll acceleration")
                                Text("Scrolls further the faster you turn the wheel.")
                            }
                        }
                    }
                }
                Section {
                    Toggle("Use a separate scroll speed for this mouse", isOn: $mouse.speed.ownScrollSpeed)
                    if mouse.speed.ownScrollSpeed {
                        CommitSlider(title: "Scroll speed", value: mouse.speed.scrollSpeed, range: 0...3, step: 0.05, label: { String(format: "%.2f", $0) }) { mouse.speed.scrollSpeed = $0 }
                    }
                } header: { SectionTitle("On this Mac", info: "Applies to every profile. Your trackpad and other mice keep the speed from System Settings. Keep Naga Mac open for this.") }
            }
            .formStyle(.grouped)
        }
    }
}

struct LightsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse

    private enum Style: String, CaseIterable { case off = "Off", solid = "One color", breathing = "Breathing", spectrum = "Color cycle", wave = "Wave" }

    var body: some View {
        if let s = mouse.settings {
            let zones = LightZone.allCases.filter { s.lights[$0] != nil }
            Form {
                if let level = s.brightness {
                    CommitSlider(title: "Brightness", value: Double(level), range: 0...100, label: { "\(Int($0))%" }) {
                        mouse.change(\.brightness, to: Int($0)) { if let level = $1 { try $0.setBrightness(level, profile: $2) } }
                    }
                }
                ForEach(zones, id: \.self) { zone in
                    Section {
                        if zone == .sidePlate, mouse.plate != nil, mouse.plate != .twelve {
                            LabeledContent(zone.name, value: "Only the 12-button plate has lights")
                        } else { zoneControls(zone, s.lights[zone] ?? .off, others: zones.filter { s.lights[$0] != s.lights[zone] }) }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    @ViewBuilder private func zoneControls(_ zone: LightZone, _ effect: LightEffect, others: [LightZone]) -> some View {
        let color = color(of: effect)
        Picker(selection: Binding(get: { style(of: effect) }, set: { new in
            let c = color ?? RGB(red: 0, green: 255, blue: 0)
            store(new == .off ? .off : new == .solid ? .solid(c) : new == .breathing ? .breathing(c) : new == .spectrum ? .spectrum : .wave, zone)
        })) { ForEach(Style.allCases, id: \.self) { Text($0.rawValue).tag($0) } } label: {
            HStack(spacing: 10) {
                Text(zone.name)
                if !others.isEmpty { Button("Use for all") { others.forEach { store(effect, $0) } }.buttonStyle(.link).font(.callout) }
            }
        }
        if let color { ColorRow(color: color) { store(style(of: effect) == .solid ? .solid($0) : .breathing($0), zone) } }
    }

    private func style(of e: LightEffect) -> Style {
        switch e { case .off: .off; case .solid: .solid; case .breathing: .breathing; case .spectrum: .spectrum; case .wave: .wave }
    }
    private func color(of e: LightEffect) -> RGB? {
        switch e { case .solid(let c), .breathing(let c): c; default: nil }
    }
    private func store(_ e: LightEffect, _ zone: LightZone) {
        mouse.change(\.lights[zone], to: e) { if let e = $1 { try $0.setLight(e, zone: zone, profile: $2) } }
    }
}

/// Waits until the color stops changing, so dragging in the color panel doesn't flood the mouse.
private struct ColorRow: View {
    let color: RGB
    let commit: (RGB) -> Void
    @State private var picked: Color?
    @State private var pending: Task<Void, Never>?

    var body: some View {
        ColorPicker("Color", selection: Binding(
            get: { picked ?? Color(.sRGB, red: Double(color.red) / 255, green: Double(color.green) / 255, blue: Double(color.blue) / 255) },
            set: { new in
                picked = new
                pending?.cancel()
                pending = Task {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled, let c = NSColor(new).usingColorSpace(.sRGB) else { return }
                    func byte(_ v: CGFloat) -> UInt8 { UInt8((min(max(v, 0), 1) * 255).rounded()) }
                    commit(RGB(red: byte(c.redComponent), green: byte(c.greenComponent), blue: byte(c.blueComponent)))
                    picked = nil
                }
            }), supportsOpacity: false)
    }
}

struct DeviceView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var trusted = AXIsProcessTrusted()
    @State private var nickname = ""
    @FocusState private var isNaming: Bool

    var body: some View {
        if let info = mouse.info, let s = mouse.settings {
            Form {
                Section(mouse.model.fullName) {
                    TextField("Name", text: $nickname, prompt: Text(mouse.model.name)).focused($isNaming)
                        .onSubmit { mouse.setNickname(nickname) }
                        .onChange(of: isNaming) { if !isNaming { mouse.setNickname(nickname) } }
                    LabeledContent("Connection", value: info.isWireless ? "2.4 GHz dongle" : "Cable")
                    if info.plate == nil { PlatePicker(mouse: mouse) } else if !mouse.model.hasFixedPlate, let plate = info.plate { LabeledContent("Side plate", value: plate.name) }
                    LabeledContent("Firmware", value: info.firmware)
                    if !mouse.model.isTested {
                        LabeledContent {
                            Link("Send feedback", destination: Links.report(mouse.model.fullName))
                        } label: {
                            Text("Support for this model is new")
                            Text("It's based on what other owners recorded, so each change is read back to check it.")
                        }
                    }
                }
                Section("Performance and power") {
                    Picker(selection: Binding(get: { s.polling }, set: { mouse.change(\.polling, to: $0) { try $0.setPolling($1, profile: $2) } })) {
                        ForEach(PollingRate.allCases, id: \.self) { Text("\($0.hertz) Hz").tag($0) }
                    } label: { SectionTitle("Polling rate", info: "How often the mouse reports its position. 1000 Hz is smoothest. Lower rates save battery." + (mouse.model.isTested ? " Kept in \(mouse.name(of: mouse.active))." : "")) }
                    if let seconds = info.sleepSeconds {
                        CommitSlider(title: "Sleep after", value: Double(seconds) / 60, range: 1...15, label: { "\(Int($0)) min" }) { mouse.setSleep(seconds: Int($0) * 60) }
                    }
                    if let percent = info.lowBatteryPercent {
                        CommitSlider(title: "Low battery warning at", value: Double(percent), range: 5...50, label: { "\(Int($0))%" }) { mouse.setLowBattery(percent: Int($0)) }
                    }
                }
                Section("Naga Mac") {
                    Toggle(isOn: Binding(get: { app.opensAtLogin }, set: { app.opensAtLogin = $0 })) {
                        Text("Open at login")
                        Text("Needed for switching profiles by app, for buttons that open apps or type text, and for this Mac's own speeds.")
                    }
                    LabeledContent {
                        if trusted { Label("Allowed", systemImage: "checkmark").foregroundStyle(.secondary) } else { Button("Allow…") { app.askForAccessibility() } }
                    } label: {
                        Text("Accessibility permission")
                        Text("Needed for buttons that type text and for checking the shortcuts in app menus.")
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear { nickname = mouse.record.nickname ?? "" }
            .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in trusted = AXIsProcessTrusted() }
        }
    }
}
