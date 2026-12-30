import Foundation

/// One 90-byte message on the mouse's control channel.
///
/// Layout: status, transaction ID, remaining packets (2), protocol type, data size,
/// command class, command ID, 80 argument bytes, checksum, reserved.
public struct RazerReport: Equatable, Sendable {
    public static let length = 90
    public static let argumentCapacity = 80

    public enum Status: UInt8, Sendable {
        case new = 0, busy = 1, success = 2, failure = 3, timeout = 4, unsupported = 5
    }

    public var status: UInt8 = 0
    public var transaction: UInt8
    public var size: UInt8
    public var commandClass: UInt8
    public var command: UInt8
    public var arguments: [UInt8]

    public init(transaction: UInt8 = 0x1F, commandClass: UInt8, command: UInt8, size: UInt8, arguments: [UInt8] = []) {
        precondition(arguments.count <= Self.argumentCapacity && size <= Self.argumentCapacity)
        self.transaction = transaction
        self.commandClass = commandClass
        self.command = command
        self.size = size
        self.arguments = arguments + Array(repeating: 0, count: Self.argumentCapacity - arguments.count)
    }

    public var bytes: [UInt8] {
        var out: [UInt8] = [status, transaction, 0, 0, 0, size, commandClass, command]
        out += arguments
        out.append(Self.checksum(out))
        out.append(0)
        return out
    }

    /// XOR of bytes 2 through 87.
    static func checksum(_ bytes: [UInt8]) -> UInt8 {
        bytes[2..<88].reduce(0, ^)
    }

    /// Fails when the length or checksum is wrong.
    public init?(bytes: [UInt8]) {
        guard bytes.count == Self.length, Self.checksum(bytes) == bytes[88] else { return nil }
        status = bytes[0]
        transaction = bytes[1]
        size = bytes[5]
        commandClass = bytes[6]
        command = bytes[7]
        arguments = Array(bytes[8..<88])
    }
}
