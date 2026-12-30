import NagaCore
import SwiftUI

/// The mouse with a cell for each button and a line from the cell to the button.
struct MouseMap<Cell: View>: View {
    @ObservedObject var mouse: Mouse
    let lit: Set<MouseButton>
    var select: ((MouseButton) -> Void)?
    @ViewBuilder let cell: (MouseButton) -> Cell
    @State private var hovered: MouseButton?

    // Ordered from front to back, so the lines don't cross.
    private var left: [MouseButton] {
        listed(mouse.model.hasEdgeButtons ? [.wheelUp, .dpiFront, .dpiRear, .tiltLeft, .scrollMode, .profile] : [.wheelUp, .tiltLeft, .wheelDown, .topFront, .dpiFront, .profile])
    }
    private var right: [MouseButton] {
        listed(mouse.model.hasEdgeButtons ? [.right, .wheelClick, .tiltRight, .wheelDown, .ringFinger, .aiPrompt] : [.right, .wheelClick, .tiltRight, .topRear, .dpiRear])
    }
    private func listed(_ buttons: [MouseButton]) -> [MouseButton] { buttons.filter(mouse.bodyButtons.contains) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 34) {
                column(left)
                MouseDrawing(model: mouse.model, plate: mouse.plate ?? .none, lit: lit, hovered: hovered, hover: { hovered = $0 }, select: select)
                    .frame(width: MouseDrawing.size.width, height: MouseDrawing.size.height)
                    .anchorPreference(key: Frames.self, value: .bounds) { [0: $0] }
                column(right)
            }
            .overlayPreferenceValue(Frames.self) { frames in GeometryReader { lines(frames, in: $0) }.allowsHitTesting(false) }
            sideButtons
        }
    }

    @ViewBuilder private var sideButtons: some View {
        if !mouse.plateButtons.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Side buttons").font(.headline)
                    Spacer()
                    // Mice that can't tell which plate they have need to be told again after a swap.
                    if mouse.info?.plate == nil { PlatePicker(mouse: mouse).labelsHidden().fixedSize().controlSize(.small) }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: mouse.plate == .two ? 2 : 3), spacing: 6) {
                    ForEach(mouse.plateButtons, content: hoverable)
                }
            }
        } else if mouse.plate == nil {
            VStack(spacing: 10) {
                Text("Which side plate is on your mouse?").font(.headline)
                PlatePicker(mouse: mouse).labelsHidden().pickerStyle(.segmented).fixedSize()
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
        } else {
            Text("Attach a side plate to see its buttons.").foregroundStyle(.secondary).frame(maxWidth: .infinity)
        }
    }

    private func column(_ buttons: [MouseButton]) -> some View {
        VStack(spacing: 8) {
            ForEach(buttons) { b in hoverable(b).anchorPreference(key: Frames.self, value: .bounds) { [b.id: $0] } }
        }
        .frame(minWidth: 130, maxWidth: 210)
    }

    private func hoverable(_ b: MouseButton) -> some View {
        cell(b).onHover { hovered = $0 ? b : (hovered == b ? nil : hovered) }
    }

    private func lines(_ frames: [UInt8: Anchor<CGRect>], in geometry: GeometryProxy) -> some View {
        ZStack {
            if let drawing = frames[0].map({ geometry[$0] }) {
                ForEach(left + right) { b in
                    if let end = mouse.model.spot(of: b)?.target, let frame = frames[b.id].map({ geometry[$0] }) {
                        let isLeft = left.contains(b), isLit = lit.contains(b) || hovered == b
                        let start = CGPoint(x: isLeft ? frame.maxX : frame.minX, y: frame.midY)
                        let stop = CGPoint(x: drawing.minX + end.x, y: drawing.minY + end.y)
                        let style = isLit ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary.opacity(0.45))
                        Path { p in
                            p.move(to: start)
                            p.addLine(to: CGPoint(x: start.x + (isLeft ? 14 : -14), y: start.y))
                            p.addLine(to: stop)
                        }
                        .stroke(style, style: StrokeStyle(lineWidth: isLit ? 1.5 : 0.75, lineJoin: .round))
                        Circle().fill(style).frame(width: isLit ? 6 : 4).position(stop)
                    }
                }
            }
        }
    }

    private struct Frames: PreferenceKey {
        static var defaultValue: [UInt8: Anchor<CGRect>] { [:] }
        static func reduce(value: inout [UInt8: Anchor<CGRect>], nextValue: () -> [UInt8: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
    }
}

/// One button's name and what it does.
struct ButtonCell: View {
    let name: String
    let value: String
    var isSelected = false
    /// Left as it came from the factory, so it's shown more quietly.
    var isQuiet = false
    var warning: String?
    var mark: String?
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.caption).foregroundStyle(.secondary)
                Text(value).font(.callout.weight(.medium)).foregroundStyle(isQuiet ? .secondary : .primary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if let warning { Image(systemName: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).help(warning).accessibilityLabel(warning) }
            if let mark { Image(systemName: mark).foregroundStyle(.tint) }
        }
        .padding(.horizontal, 10).frame(height: 40)
        .background(isSelected ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.quaternary.opacity(isHovered ? 0.8 : 0.4)), in: .rect(cornerRadius: 8))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator.opacity(0.6)), lineWidth: isSelected ? 1.5 : 0.5) }
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// The mouse from above, following the outline in the manual. Drawn on a 190 × 300 grid.
struct MouseDrawing: View {
    let model: MouseModel
    let plate: SidePlate
    var lit: Set<MouseButton> = []
    var hovered: MouseButton?
    var hover: (MouseButton?) -> Void = { _ in }
    var select: ((MouseButton) -> Void)?
    @Environment(\.colorScheme) private var scheme

    static let size = CGSize(width: 190, height: 300)

    private static let body = Path { p in
        p.move(to: CGPoint(x: 46, y: 14))
        p.addCurve(to: CGPoint(x: 142, y: 14), control1: CGPoint(x: 75, y: 4), control2: CGPoint(x: 112, y: 4))
        p.addCurve(to: CGPoint(x: 156, y: 92), control1: CGPoint(x: 152, y: 30), control2: CGPoint(x: 150, y: 70))
        p.addCurve(to: CGPoint(x: 178, y: 168), control1: CGPoint(x: 164, y: 112), control2: CGPoint(x: 177, y: 132))
        p.addCurve(to: CGPoint(x: 100, y: 294), control1: CGPoint(x: 180, y: 240), control2: CGPoint(x: 148, y: 294))
        p.addCurve(to: CGPoint(x: 26, y: 190), control1: CGPoint(x: 52, y: 294), control2: CGPoint(x: 28, y: 246))
        p.addCurve(to: CGPoint(x: 34, y: 92), control1: CGPoint(x: 25, y: 150), control2: CGPoint(x: 30, y: 122))
        p.addCurve(to: CGPoint(x: 46, y: 14), control1: CGPoint(x: 36, y: 64), control2: CGPoint(x: 36, y: 32))
        p.closeSubpath()
    }

    private static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat = 4) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: r)
    }

    private static let spots: [(Spot, Path)] = [
        (.right, Path { p in
            p.move(to: CGPoint(x: 113, y: 14))
            p.addLine(to: CGPoint(x: 138, y: 18))
            p.addCurve(to: CGPoint(x: 146, y: 108), control1: CGPoint(x: 144, y: 40), control2: CGPoint(x: 142, y: 80))
            p.addLine(to: CGPoint(x: 113, y: 108))
            p.closeSubpath()
        }),
        (.left, Path { p in
            p.move(to: CGPoint(x: 77, y: 14))
            p.addLine(to: CGPoint(x: 57, y: 18))
            p.addCurve(to: CGPoint(x: 52, y: 108), control1: CGPoint(x: 52, y: 40), control2: CGPoint(x: 54, y: 80))
            p.addLine(to: CGPoint(x: 77, y: 108))
            p.closeSubpath()
        }),
        (.edgeFront, Self.box(41, 22, 11, 26)), (.edgeRear, Self.box(39, 52, 11, 26)),
        (.wheelUp, Self.box(86, 30, 18, 16)), (.wheelClick, Self.box(86, 48, 18, 20)), (.wheelDown, Self.box(86, 70, 18, 16)),
        (.tiltLeft, Self.box(79, 48, 5, 20, 2)), (.tiltRight, Self.box(106, 48, 5, 20, 2)),
        (.topFront, Self.box(86, 96, 18, 15)), (.topRear, Self.box(86, 116, 18, 19)),
        (.ringFinger, Path { p in
            p.move(to: CGPoint(x: 156, y: 104))
            p.addCurve(to: CGPoint(x: 172, y: 186), control1: CGPoint(x: 164, y: 124), control2: CGPoint(x: 173, y: 146))
            p.addLine(to: CGPoint(x: 164, y: 184))
            p.addCurve(to: CGPoint(x: 156, y: 104), control1: CGPoint(x: 164, y: 150), control2: CGPoint(x: 158, y: 128))
            p.closeSubpath()
        }),
    ]

    private var parts: [(MouseButton, Path)] {
        var list = model.body.compactMap { b in Self.spots.first { $0.0 == model.spot(of: b) }.map { (b, $0.1) } }
        let side = plate.buttons, columns = plate == .two ? 1 : 3, rows = max(1, side.count / columns)
        for (i, b) in side.enumerated() {
            // Rows run front to back on the 12-button plate, seen edge-on from above.
            let row = plate == .six ? i % 3 : i / columns, column = plate == .six ? i / 3 : i % columns
            let height = 88 / CGFloat(plate == .six ? 3 : rows)
            list.append((b, Self.box(29 + CGFloat(column) * 9, 112 + CGFloat(row) * height, 7.5, height - 3, 2)))
        }
        return list
    }

    var body: some View {
        let dark = scheme == .dark
        ZStack {
            Self.body.fill(LinearGradient(colors: dark ? [Color(white: 0.27), Color(white: 0.13)] : [Color(white: 0.97), Color(white: 0.83)], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(dark ? 0.5 : 0.22), radius: 12, y: 6)
            Self.body.stroke(LinearGradient(colors: [.white.opacity(dark ? 0.35 : 0.9), .black.opacity(dark ? 0.4 : 0.25)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            Self.box(82, 24, 26, 116, 8).fill(.black.opacity(dark ? 0.35 : 0.12))
            ForEach(parts, id: \.0) { button, path in
                let isLit = lit.contains(button)
                path.fill(isLit ? AnyShapeStyle(.tint) : AnyShapeStyle((dark ? Color.white : .black).opacity(hovered == button ? 0.34 : button == .left || button == .right ? 0.06 : 0.16)))
                path.stroke((dark ? Color.white : .black).opacity(0.18), lineWidth: 0.7)
                path.fill(.clear).contentShape(path)
                    .onTapGesture { select?(button) }
                    .onHover { hover($0 ? button : nil) }
                    .help(model.name(of: button))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A place on the drawing, and where the line from a button's cell ends. The profile button is underneath, so it has none.
enum Spot {
    case left, right, wheelUp, wheelClick, wheelDown, tiltLeft, tiltRight, edgeFront, edgeRear, topFront, topRear, ringFinger

    var target: CGPoint {
        switch self {
        case .left: CGPoint(x: 62, y: 44)
        case .right: CGPoint(x: 130, y: 44)
        case .wheelUp: CGPoint(x: 95, y: 37)
        case .wheelClick: CGPoint(x: 95, y: 52)
        case .wheelDown: CGPoint(x: 95, y: 79)
        case .tiltLeft: CGPoint(x: 81, y: 64)
        case .tiltRight: CGPoint(x: 109, y: 64)
        case .edgeFront: CGPoint(x: 46, y: 36)
        case .edgeRear: CGPoint(x: 44, y: 66)
        case .topFront: CGPoint(x: 95, y: 103)
        case .topRear: CGPoint(x: 95, y: 125)
        case .ringFinger: CGPoint(x: 166, y: 146)
        }
    }
}

extension MouseModel {
    func spot(of button: MouseButton) -> Spot? {
        switch button {
        case .left: .left
        case .right: .right
        case .wheelUp: .wheelUp
        case .wheelClick: .wheelClick
        case .wheelDown: .wheelDown
        case .tiltLeft: .tiltLeft
        case .tiltRight: .tiltRight
        case .dpiFront: hasEdgeButtons ? .edgeFront : .topFront
        case .dpiRear: hasEdgeButtons ? .edgeRear : .topRear
        case .scrollMode, .topFront: .topFront
        case .aiPrompt, .topRear: .topRear
        case .ringFinger: .ringFinger
        default: nil
        }
    }
}

/// Lets people say which side plate they have, for mice that can't tell.
struct PlatePicker: View {
    @ObservedObject var mouse: Mouse

    var body: some View {
        Picker("Side plate", selection: Binding(get: { mouse.plate }, set: { mouse.record.plate = $0 })) {
            if mouse.plate == nil { Text("Choose").tag(SidePlate?.none) }
            ForEach(mouse.model.plates, id: \.self) { Text($0.name).tag(SidePlate?.some($0)) }
        }
    }
}
