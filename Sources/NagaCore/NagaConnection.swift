import Foundation
import IOKit.hid

public enum NagaError: Error, LocalizedError, Equatable {
    case notConnected
    case io(IOReturn)
    case noAnswer
    case unsupported(UInt8, UInt8)
    case rejected(UInt8, UInt8)
    case verifyFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected: "The mouse isn't connected."
        case .io(let code): "macOS couldn't talk to the mouse (error \(String(format: "0x%08x", code)))."
        case .noAnswer: "The mouse didn't answer. It may be asleep. Move it and try again."
        case .unsupported(let c, let i): String(format: "The mouse doesn't support this setting (%02X %02X).", c, i)
        case .rejected(let c, let i): String(format: "The mouse refused this setting (%02X %02X).", c, i)
        case .verifyFailed(let what): "\(what) was sent, but the mouse reported a different value back."
        }
    }

    /// The mouse answered that it won't do this, rather than not answering.
    var isRefusal: Bool { switch self { case .unsupported, .rejected: true; default: false } }
}

/// Something that carries commands to a mouse and brings back the 80 argument bytes of its answer.
public protocol MouseLink: AnyObject, Sendable {
    var model: MouseModel { get }
    var isWireless: Bool { get }
    /// - Parameters:
    ///   - transaction: The number to send with the command, or nil for the usual one.
    ///   - echo: How many leading arguments the answer must repeat to count as the answer to this command.
    func send(_ commandClass: UInt8, _ command: UInt8, size: UInt8, _ arguments: [UInt8], transaction: UInt8?, echo: Int) throws -> [UInt8]
}

extension MouseLink {
    @discardableResult public func send(_ commandClass: UInt8, _ command: UInt8, size: UInt8, _ arguments: [UInt8] = []) throws -> [UInt8] {
        try send(commandClass, command, size: size, arguments, transaction: nil, echo: 0)
    }
}

/// A supported mouse, or its dongle, that's plugged in.
public struct MousePort: Hashable, @unchecked Sendable {
    public let model: MouseModel
    public let isWireless: Bool
    /// The USB socket, which macOS also gives to the pointer it moves.
    public let location: Int
    /// The serial number in the USB details. A dongle can report zeros.
    public let usbSerial: String
    /// Different each time something is plugged in.
    public let entry: UInt64
    let device: IOHIDDevice

    public static func == (a: MousePort, b: MousePort) -> Bool { a.entry == b.entry }
    public func hash(into hasher: inout Hasher) { hasher.combine(entry) }
}

/// Everything from Razer that macOS sees right now.
public struct RazerDevices: Sendable {
    public static let usbVendor = 0x1532, bluetoothVendor = 0x068E

    public var ports: [MousePort] = []
    public var bluetooth: [MouseModel] = []
    /// Razer mice this app can't change, by name and USB number.
    public var unsupported: [Unsupported] = []

    public struct Unsupported: Hashable, Sendable {
        public let name: String
        public let productID: Int
        public init(name: String, productID: Int) { self.name = name; self.productID = productID }
    }

    public init() {}

    public static func find() -> RazerDevices {
        let manager = IOHIDManagerCreate(kCFAllocatorDefault, 0)
        IOHIDManagerSetDeviceMatchingMultiple(manager, [[kIOHIDVendorIDKey: usbVendor], [kIOHIDVendorIDKey: bluetoothVendor]] as CFArray)
        return RazerDevices((IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice>) ?? [])
    }

    init(_ devices: Set<IOHIDDevice>) {
        func int(_ d: IOHIDDevice, _ key: String) -> Int { IOHIDDeviceGetProperty(d, key as CFString) as? Int ?? 0 }
        func text(_ d: IOHIDDevice, _ key: String) -> String { IOHIDDeviceGetProperty(d, key as CFString) as? String ?? "" }
        var others = Set<Unsupported>(), onBluetooth = Set<MouseModel>()
        for d in devices {
            let product = int(d, kIOHIDProductIDKey), name = text(d, kIOHIDProductKey)
            if int(d, kIOHIDVendorIDKey) == Self.bluetoothVendor {
                if let model = MouseModel.bluetooth(product) { onBluetooth.insert(model) }
            } else if let model = MouseModel.usb(product) {
                // The interface that carries the 90-byte feature report is the one for settings.
                guard int(d, kIOHIDMaxFeatureReportSizeKey) == RazerReport.length else { continue }
                var entry: UInt64 = 0
                IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(d), &entry)
                ports.append(MousePort(model: model, isWireless: product == model.dongleID, location: int(d, kIOHIDLocationIDKey),
                                       usbSerial: text(d, kIOHIDSerialNumberKey), entry: entry, device: d))
            } else if Self.isMouse(named: name) { others.insert(Unsupported(name: name, productID: product)) }
        }
        ports.sort { ($0.isWireless ? 1 : 0, $0.location) < ($1.isWireless ? 1 : 0, $1.location) }
        bluetooth = onBluetooth.sorted { $0.name < $1.name }
        unsupported = others.sorted { $0.name < $1.name }
    }

    /// Razer keyboards also call themselves mice, so go by the names Razer gives its mice.
    static func isMouse(named name: String) -> Bool {
        let families = ["naga", "deathadder", "viper", "basilisk", "mamba", "lancehead", "cobra", "orochi", "atheris", "abyssus", "diamondback",
                        "taipan", "imperator", "ouroboros", "pro click", "mouse"]
        return families.contains { name.localizedCaseInsensitiveContains($0) } && !["dock", "mat", "bungee"].contains { name.localizedCaseInsensitiveContains($0) }
    }
}

/// Sends commands over the mouse's control interface. Calls block, so keep them off the main thread.
public final class NagaConnection: MouseLink, @unchecked Sendable {
    public let port: MousePort
    public var model: MouseModel { port.model }
    public var isWireless: Bool { port.isWireless }

    private let lock = NSLock()
    private var nextTransaction: UInt8 = 0

    public init(_ port: MousePort) throws {
        let result = IOHIDDeviceOpen(port.device, 0)
        guard result == kIOReturnSuccess else { throw NagaError.io(result) }
        self.port = port
    }

    deinit { IOHIDDeviceClose(port.device, 0) }

    /// The Naga V3 Pro takes any number, so counting tells a late answer from the right one. The others are known to take 1F.
    private func transaction() -> UInt8 {
        guard model.isTested else { return 0x1F }
        nextTransaction = (nextTransaction + 1) % 0x1F
        return nextTransaction
    }

    public func send(_ commandClass: UInt8, _ command: UInt8, size: UInt8, _ arguments: [UInt8], transaction fixed: UInt8?, echo: Int) throws -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        for _ in 0..<4 {
            let request = RazerReport(transaction: fixed ?? transaction(), commandClass: commandClass, command: command,
                                      size: size, arguments: arguments)
            var out = request.bytes
            let sent = IOHIDDeviceSetReport(port.device, kIOHIDReportTypeFeature, 0, &out, out.count)
            guard sent == kIOReturnSuccess else { throw NagaError.io(sent) }

            // A busy mouse finishes the same command, so read again instead of sending it twice.
            polling: for attempt in 0..<12 {
                usleep(attempt == 0 ? (isWireless ? 32_000 : 8_000) : 20_000)
                var buffer = [UInt8](repeating: 0, count: RazerReport.length)
                var length = CFIndex(buffer.count)
                let got = IOHIDDeviceGetReport(port.device, kIOHIDReportTypeFeature, 0, &buffer, &length)
                guard got == kIOReturnSuccess else { throw NagaError.io(got) }
                guard let reply = RazerReport(bytes: buffer), reply.transaction == request.transaction,
                      reply.commandClass == commandClass, reply.command == command else { continue }
                switch RazerReport.Status(rawValue: reply.status) {
                case .success:
                    if reply.arguments.prefix(echo) == request.arguments.prefix(echo) { return reply.arguments }
                case .unsupported: throw NagaError.unsupported(commandClass, command)
                case .failure: throw NagaError.rejected(commandClass, command)
                case .timeout: break polling
                default: continue
                }
            }
        }
        throw NagaError.noAnswer
    }
}
