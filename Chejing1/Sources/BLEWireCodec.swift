import Foundation

// MGControl 0.91.12 offline reconstruction. No credentials or authentication.
// Implemented from addresses in REPORT.md; not compiled on iOS or vehicle-tested.
public enum BLEWireError: Error {
    case malformedFrame, invalidCRC, unsupportedFlags, invalidSequence
    case oversizedMessage, invalidTime, expiredFragments, orphanFragment, queueFull
}

public struct BLEWireFrame: Equatable {
    public let flags: UInt8
    public let sequence: UInt8
    public let payload: Data
    public init(flags: UInt8, sequence: UInt8, payload: Data) {
        self.flags = flags; self.sequence = sequence; self.payload = payload
    }
    // 0x10016572c: CRC-16/CCITT-FALSE, no reflection or final XOR.
    public static func crc(_ bytes: Data) -> UInt16 {
        var value: UInt16 = 0xffff
        for byte in bytes {
            value ^= UInt16(byte) << 8
            for _ in 0..<8 {
                value = (value & 0x8000 != 0) ? (value &<< 1) ^ 0x1021 : value &<< 1
            }
        }
        return value
    }
    // 0x100165220: 5A | BE16(payload.count + 2) | flags | seq | payload | BE16(CRC)
    public func encoded() throws -> Data {
        guard flags <= 0x1f else { throw BLEWireError.unsupportedFlags }
        guard flags & 3 != 0 || sequence == 0 else { throw BLEWireError.invalidSequence }
        guard payload.count <= 0x4000 else { throw BLEWireError.oversizedMessage }
        let length = payload.count + 2
        var data = Data([0x5a, UInt8(length >> 8), UInt8(length & 255), flags, sequence])
        data.append(payload)
        let checksum = Self.crc(data)
        data.append(UInt8(checksum >> 8)); data.append(UInt8(checksum & 255))
        return data
    }
    // 0x100165f04: one entire GATT notification is one wire frame.
    public static func decode(_ data: Data) throws -> Self {
        let bytes = [UInt8](data)
        guard (7...0x4007).contains(bytes.count), bytes[0] == 0x5a,
              (Int(bytes[1]) << 8 | Int(bytes[2])) == bytes.count - 5
        else { throw BLEWireError.malformedFrame }
        guard bytes[3] <= 0x1f else { throw BLEWireError.unsupportedFlags }
        guard bytes[3] & 3 != 0 || bytes[4] == 0 else { throw BLEWireError.invalidSequence }
        let checksum = UInt16(bytes[bytes.count - 2]) << 8 | UInt16(bytes[bytes.count - 1])
        guard Self.crc(Data(bytes.dropLast(2))) == checksum else { throw BLEWireError.invalidCRC }
        return Self(flags: bytes[3], sequence: bytes[4], payload: Data(bytes[5..<(bytes.count - 2)]))
    }
    // 0x1001658b4: caller supplies bits 2...4 only. These bits have no meaning assigned here.
    public static func encodeMessage(_ message: Data, flags: UInt8,
                                     maximumWriteLength: Int) throws -> [Data] {
        guard flags & 0xe3 == 0 else { throw BLEWireError.unsupportedFlags }
        guard !message.isEmpty, message.count <= 0x4000, maximumWriteLength >= 8
        else { throw BLEWireError.oversizedMessage }
        let capacity = min(maximumWriteLength, 160) - 7
        let count = (message.count + capacity - 1) / capacity
        guard count <= 256 else { throw BLEWireError.oversizedMessage }
        let bytes = [UInt8](message)
        return try (0..<count).map { index in
            let kind: UInt8 = count == 1 ? 0 : (index == 0 ? 1 : (index == count - 1 ? 3 : 2))
            let start = index * capacity
            return try Self(flags: flags | kind, sequence: UInt8(index),
                            payload: Data(bytes[start..<min(start + capacity, bytes.count)])).encoded()
        }
    }
}

public struct BLEWireReassembler {
    private struct Pending {
        let started: TimeInterval
        let flags: UInt8
        var sequence: UInt8
        var payload: Data
    }
    private var pending: Pending?
    private var lastTime: TimeInterval?
    public init() {}
    public mutating func reset() { pending = nil; lastTime = nil }
    // 0x100164bd8: timeout is age from FIRST fragment, not an inter-fragment timer.
    // Use monotonic uptime (ProcessInfo.processInfo.systemUptime).
    public mutating func accept(_ frame: BLEWireFrame, now: TimeInterval) throws -> Data? {
        guard frame.flags <= 0x1f else {
            pending = nil; throw BLEWireError.unsupportedFlags
        }
        guard now.isFinite, now >= 0, lastTime.map({ now >= $0 }) ?? true else {
            reset(); throw BLEWireError.invalidTime
        }
        lastTime = now
        if let current = pending, now - current.started >= 3 {
            pending = nil
            if frame.flags & 2 != 0 { throw BLEWireError.expiredFragments }
        }
        guard frame.payload.count <= 0x4000 else {
            pending = nil; throw BLEWireError.oversizedMessage
        }
        switch frame.flags & 3 {
        case 0:
            pending = nil
            guard frame.sequence == 0 else { throw BLEWireError.invalidSequence }
            return frame.payload
        case 1:
            pending = nil
            guard frame.sequence == 0 else { throw BLEWireError.invalidSequence }
            pending = Pending(started: now, flags: frame.flags & 0x1c,
                              sequence: 0, payload: frame.payload)
            return nil
        default:
            guard var current = pending else { throw BLEWireError.orphanFragment }
            guard current.sequence != 255, frame.sequence == current.sequence + 1,
                  frame.flags & 0x1c == current.flags else {
                pending = nil; throw BLEWireError.invalidSequence
            }
            current.payload.append(frame.payload)
            guard current.payload.count <= 0x4000 else {
                pending = nil; throw BLEWireError.oversizedMessage
            }
            if frame.flags & 3 == 3 { pending = nil; return current.payload }
            current.sequence = frame.sequence; pending = current
            return nil
        }
    }
}

public struct BLEWireWriteQueue {
    public private(set) var packets: [Data] = []
    public private(set) var byteCount = 0
    public init() {}
    // 0x100164904: validate all packets before changing the queue.
    public mutating func enqueue(_ batch: [Data]) throws {
        guard (1...256).contains(batch.count), packets.count + batch.count <= 256,
              batch.allSatisfy({ $0.count <= 160 }) else { throw BLEWireError.queueFull }
        let added = batch.reduce(0) { $0 + $1.count }
        guard byteCount + added <= 32768 else { throw BLEWireError.queueFull }
        for packet in batch { _ = try BLEWireFrame.decode(packet) }
        packets.append(contentsOf: batch); byteCount += added
    }
    public mutating func popFirst() -> Data? {
        guard !packets.isEmpty else { return nil }
        let value = packets.removeFirst(); byteCount -= value.count; return value
    }
    public mutating func reset() { packets.removeAll(); byteCount = 0 }
}
