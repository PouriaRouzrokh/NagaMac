import NagaCore
import SwiftUI

struct ButtonsView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var mouse: Mouse
    @State private var layer = Layer.normal
    @State private var selected: MouseButton = MouseButton(id: 0x40)!

    var body: some View {
        VStack(spacing: 0) {
            mismatchBanner
            HStack(spacing: 0) {
                ScrollView {
                    VStack(spacing: 10) {
                        if mouse.model.hasHypershift { layerPicker }
                        MouseMap(mouse: mouse, lit: [selected], select: { selected = $0 }) { b in
                            let slot = ButtonSlot(b, layer), value = mouse.title(mouse.assignment(slot))
                            Button { selected = b } label: {
                                ButtonCell(name: mouse.model.name(of: b), value: value, isSelected: b == selected, isQuiet: mouse.isFactory(slot), warning: mouse.warning(for: slot))
                            }
                            .buttonStyle(.plain)
                            .contextMenu { if !b.isLocked { Button("Reset") { Task { await mouse.resetButton(slot) } }.disabled(mouse.isFactory(slot)) } }
                            .accessibilityLabel("\(mouse.model.name(of: b)), \(value)")
                            .accessibilityAddTraits(b == selected ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20).padding(.vertical, 14)
                    .frame(maxWidth: 760).frame(maxWidth: .infinity)
                }
                Divider()
                ActionEditor(slot: ButtonSlot(selected, layer))
                    .id([mouse.active, Int(selected.id), Int(layer.rawValue)])
                    .frame(width: 316)
            }
        }
        .onChange(of: mouse.plate) { keepSelectionVisible() }
        .onAppear(perform: keepSelectionVisible)
    }

    private var layerPicker: some View {
        HStack(spacing: 8) {
            Picker("Layer", selection: $layer) {
                Text("Normal").tag(Layer.normal)
                Text("Hypershift").tag(Layer.hypershift)
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            InfoTip("Hypershift is a second set of actions. They work while you hold the ring-finger button.")
        }
    }

    private func keepSelectionVisible() {
        if !mouse.present.contains(selected) { selected = mouse.plateButtons.first ?? .wheelClick }
    }

    @ViewBuilder private var mismatchBanner: some View {
        let wrong = Set(mouse.mismatched.map(\.button)).sorted { $0.id < $1.id }
        if !wrong.isEmpty {
            Banner(text: "Made for a Mac, so \(wrong.count == 1 ? "it" : "they") won't work in Windows: \(wrong.map(mouse.model.name).joined(separator: ", "))") {
                if mouse.mismatched.contains(where: { if case .device = mouse.assignment($0) { true } else { false } }) {
                    Button("Change ⌘ to Ctrl") { Task { await mouse.convertToWindows(mouse.mismatched) } }.disabled(mouse.status == .saving)
                }
            }
            Divider()
        }
    }
}
