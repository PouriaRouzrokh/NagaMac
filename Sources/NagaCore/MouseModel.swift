/// What one kind of mouse has: its USB numbers, buttons, side plates and the settings it understands.
public struct MouseModel: Hashable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let cableID: Int?
    public let dongleID: Int?
    public let bluetoothID: Int?
    public let maxDPI: Int
    /// Buttons on the mouse itself. The side plate's come from `plates`.
    public let body: [MouseButton]
    public let plates: [SidePlate]
    public let lights: [LightZone]
    /// How many onboard profiles fit in the mouse.
    public var profileSlots = 5
    /// Checked on a real mouse with this app. The others follow what owners have recorded from theirs.
    public var isTested = false
    public var hasWheelModes = false
    public var hasHypershift = false
    public var hasDoublePress = false
    /// Its battery can be charged, so it isn't an AA or AAA one.
    public var isRechargeable = true
    /// Something worth knowing about its battery reading.
    public var batteryNote: String?
    /// The transaction number each side button's write needs to take effect at once. Nil when any number does.
    var sideButtonTransactions: [UInt8]?
    /// Sends sideways scrolling as 09 and 0A instead of 68 and 69.
    var hasOldTilt = false

    public var buttons: [MouseButton] { body + plates.flatMap(\.buttons) }
    public var hasFixedPlate: Bool { plates.count == 1 }
    public var fullName: String { "Razer " + name }

    public static let nagaV3Pro = MouseModel(
        id: "nagaV3Pro", name: "Naga V3 Pro", cableID: 0xE7, dongleID: 0xE8, bluetoothID: 0xE9, maxDPI: 50_000,
        body: [.left, .right, .wheelClick, .tiltLeft, .tiltRight, .wheelUp, .wheelDown, .dpiFront, .dpiRear, .scrollMode, .aiPrompt, .ringFinger, .profile],
        plates: [.twelve, .six, .two], lights: [.wheel, .logo, .sidePlate], isTested: true, hasWheelModes: true, hasHypershift: true, hasDoublePress: true,
        batteryNote: "This number comes from the mouse. After a full charge it can stay at 100% for about 20 hours of use before it starts to drop.")

    public static let nagaV2Pro = MouseModel(
        id: "nagaV2Pro", name: "Naga V2 Pro", cableID: 0xA7, dongleID: 0xA8, bluetoothID: 0xA9, maxDPI: 30_000,
        body: [.left, .right, .wheelClick, .tiltLeft, .tiltRight, .wheelUp, .wheelDown, .topFront, .topRear, .profile],
        plates: [.twelve, .six, .two], lights: [.logo, .sidePlate])

    public static let nagaV2HyperSpeed = MouseModel(
        id: "nagaV2HyperSpeed", name: "Naga V2 HyperSpeed", cableID: nil, dongleID: 0xB4, bluetoothID: 0xB5, maxDPI: 30_000,
        body: [.left, .right, .wheelClick, .tiltLeft, .tiltRight, .wheelUp, .wheelDown, .dpiFront, .dpiRear],
        plates: [.twelve], lights: [], profileSlots: 1, isRechargeable: false,
        sideButtonTransactions: [0x07, 0x1C, 0x1D, 0x1E, 0x00, 0x01, 0x02, 0x03, 0x08, 0x04, 0x05, 0x06])

    public static let nagaPro = MouseModel(
        id: "nagaPro", name: "Naga Pro", cableID: 0x8F, dongleID: 0x90, bluetoothID: 0x92, maxDPI: 20_000,
        body: [.left, .right, .wheelClick, .tiltLeft, .tiltRight, .wheelUp, .wheelDown, .dpiFront, .dpiRear, .profile],
        plates: [.twelve, .six, .two], lights: [.wheel, .logo, .sidePlate], hasOldTilt: true)

    public static let all: [MouseModel] = [.nagaV3Pro, .nagaV2Pro, .nagaV2HyperSpeed, .nagaPro]

    public static func usb(_ productID: Int) -> MouseModel? { all.first { $0.cableID == productID || $0.dongleID == productID } }
    public static func bluetooth(_ productID: Int) -> MouseModel? { all.first { $0.bluetoothID == productID } }
    public static func id(_ id: String) -> MouseModel? { all.first { $0.id == id } }

    /// Only the Naga V3 Pro has these two on its left edge. The others have them behind the wheel.
    public var hasEdgeButtons: Bool { self == .nagaV3Pro }

    public func name(of button: MouseButton) -> String {
        switch button {
        case .dpiFront: hasEdgeButtons ? "Edge front" : "Top front"
        case .dpiRear: hasEdgeButtons ? "Edge rear" : "Top rear"
        default: button.name
        }
    }

    /// Every button on both layers as it comes from the factory.
    public var factoryLayout: [ButtonSlot: [UInt8]] {
        Dictionary(uniqueKeysWithValues: buttons.flatMap { b in layers.map { (ButtonSlot(b, $0), b.factoryBytes) } })
    }

    public var layers: [Layer] { hasHypershift ? Layer.allCases : [.normal] }

    public var factorySettings: ProfileSettings {
        ProfileSettings(stages: .factory, polling: .hz1000, wheelMode: hasWheelModes ? .tactile : nil, wheelCycle: hasWheelModes ? Set(WheelMode.allCases) : nil,
                        scrollAcceleration: false, smartReel: false, brightness: lights.isEmpty ? nil : 33,
                        lights: Dictionary(uniqueKeysWithValues: lights.map { ($0, .spectrum) }))
    }

    /// Changes between the bytes this mouse stores and the ones the rest of the app uses.
    func translate(_ b: [UInt8], from old: [UInt8], to new: [UInt8]) -> [UInt8] {
        guard hasOldTilt, b[0] == 0x0E, let i = old.firstIndex(of: b[2]) else { return b }
        var out = b
        out[2] = new[i]
        return out
    }
    func fromMouse(_ b: [UInt8]) -> [UInt8] { translate(b, from: [0x09, 0x0A], to: [0x68, 0x69]) }
    func toMouse(_ b: [UInt8]) -> [UInt8] { translate(b, from: [0x68, 0x69], to: [0x09, 0x0A]) }
}

extension MouseModel {
    /// What a button sends to change how the wheel feels, on mice that can.
    public var wheelAction: ButtonAction? { hasWheelModes ? .nextWheelMode : self == .nagaV2Pro ? .nextWheelStage : nil }
}
