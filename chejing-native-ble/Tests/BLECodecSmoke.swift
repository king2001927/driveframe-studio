import Foundation

@main
struct BLECodecSmoke {
    static func expectError(_ name: String, _ operation: () throws -> Void) {
        do { try operation(); fatalError("Expected error: \(name)") } catch {}
    }
    static func main() throws {
        precondition(BLEWireFrame.crc(Data("123456789".utf8)) == 0x29b1)
        for size in [1, 16, 64, 153, 154, 1024, 16384] {
            let payload = Data((0..<size).map { UInt8(truncatingIfNeeded: $0) })
            let packets = try BLEWireFrame.encodeMessage(payload, flags: 0x18, maximumWriteLength: 185)
            precondition(packets.allSatisfy { $0.count <= 160 })
            var receiver = BLEWireReassembler()
            var result: Data?
            for (index, packet) in packets.enumerated() {
                result = try receiver.accept(BLEWireFrame.decode(packet), now: Double(index) / 1000)
            }
            precondition(result == payload, "Round trip failed: \(size)")
        }
        var corrupted = try BLEWireFrame(flags: 0, sequence: 0, payload: Data([1, 2, 3])).encoded()
        corrupted[5] ^= 1
        expectError("CRC") { _ = try BLEWireFrame.decode(corrupted) }
        expectError("flags") { _ = try BLEWireFrame(flags: 0x80, sequence: 0, payload: Data()).encoded() }
        expectError("single packet sequence") { _ = try BLEWireFrame(flags: 0, sequence: 1, payload: Data()).encoded() }
        expectError("oversized") { _ = try BLEWireFrame.encodeMessage(Data(repeating: 0, count: 16385), flags: 0, maximumWriteLength: 160) }
        expectError("invalid MTU") { _ = try BLEWireFrame.encodeMessage(Data([1]), flags: 0, maximumWriteLength: 7) }
        var receiver = BLEWireReassembler()
        _ = try receiver.accept(BLEWireFrame(flags: 1, sequence: 0, payload: Data([1])), now: 1)
        expectError("out of order") { _ = try receiver.accept(BLEWireFrame(flags: 3, sequence: 2, payload: Data([2])), now: 1.1) }
        _ = try receiver.accept(BLEWireFrame(flags: 1, sequence: 0, payload: Data([1])), now: 2)
        expectError("expired fragments") { _ = try receiver.accept(BLEWireFrame(flags: 3, sequence: 1, payload: Data([2])), now: 5) }
        _ = try receiver.accept(BLEWireFrame(flags: 1, sequence: 0, payload: Data([1])), now: 6)
        expectError("clock regression") { _ = try receiver.accept(BLEWireFrame(flags: 3, sequence: 1, payload: Data([2])), now: 5.9) }
        var queue = BLEWireWriteQueue()
        let batch = try BLEWireFrame.encodeMessage(Data(repeating: 7, count: 900), flags: 0x10, maximumWriteLength: 160)
        try queue.enqueue(batch)
        let previousCount = queue.packets.count, previousBytes = queue.byteCount
        expectError("atomic batch validation") { try queue.enqueue([corrupted]) }
        precondition(queue.packets.count == previousCount && queue.byteCount == previousBytes)
        while queue.popFirst() != nil {}
        precondition(queue.byteCount == 0)
        print("BLE codec smoke tests PASS: CRC vector, 7 round trips, size/flags/sequence/timeout/clock/queue validation")
    }
}
