import Foundation
import CryptoKit

// Build in the same module as BLEAuthentication.swift; no @testable import,
// XCTest, network, Keychain, real BLE, account token or production key needed.
@main
struct BLEAuthenticationSmoke0921 {
    typealias A = BLEOfflineAuth0921
    enum TestFailure: Error { case assertion(String) }
    static var checks = 0
    static func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        checks += 1
        if try !condition() { throw TestFailure.assertion(label) }
    }
    static func expect(_ failure: A.Failure, _ body: () throws -> Void) throws {
        do { try body() } catch let error as A.Failure {
            try require(error == failure, "unexpected failure classification")
            return
        }
        throw TestFailure.assertion("expected failure was not thrown")
    }
    static func hex(_ text: String) -> Data {
        let b = Array(text.utf8)
        func nibble(_ c: UInt8) -> UInt8 { c >= 97 ? c - 87 : c - 48 }
        return Data(stride(from: 0, to: b.count, by: 2).map { nibble(b[$0]) * 16 + nibble(b[$0 + 1]) })
    }
    final class ClockBox {
        var wall = Date(timeIntervalSince1970: 1_700_000_000)
        var monotonic: TimeInterval = 100
        func read() -> A.TimeSample { A.TimeSample(wall: wall, monotonic: monotonic) }
    }
    static func scope(vehicle: String = "synthetic-vehicle") -> A.Scope {
        A.Scope(tag: "offline-synthetic", providerSessionID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
                accountID: "synthetic-account", vehicleID: vehicle, deviceID: "synthetic-device")
    }
    // Entirely synthetic bytes; never printed, even on assertion failure.
    static var testKey: Data { Data((0..<16).map { UInt8($0) }) }
    static var counter: Data { Data([0x10, 0x20, 0x30, 0x40]) }
    static var reader: Data { Data((0..<8).map { UInt8($0) }) }
    static var credential: Data { Data((0..<137).map { UInt8(truncatingIfNeeded: $0 + 0x40) }) }
    static let version = A.Frame(flags: 0x10, bytes: Data([0x02, 0x08, 0x01, 0x04, 0, 0, 0, 0]))
    static var readerFrame: A.Frame {
        var b = Data([0x01, 0x01, 0x01, 0x27, 0x80, 0xca, 0, 0, 0x22, 0x9f, 0x1e, 0x14])
        b.append(Data(repeating: 0x42, count: 20))
        b.append(contentsOf: [0x9f, 0x37, 0x08]); b.append(reader)
        return A.Frame(flags: 0x10, bytes: b)
    }
    static func material(_ box: ClockBox, until: TimeInterval = 100, from: TimeInterval = -10) -> A.Material {
        A.Material(scope: scope(), key: testKey, credential: credential, counter: counter,
                   validFrom: box.wall.addingTimeInterval(from), validUntil: box.wall.addingTimeInterval(until))
    }
    // Minimal independent BER decoder, only used by synthetic response tests.
    static func value(_ tag: [UInt8], in data: Data) throws -> Data {
        let b = [UInt8](data); var i = 0
        while i < b.count {
            var actual = [b[i]]; i += 1
            if actual[0] & 0x1f == 0x1f {
                guard i < b.count else { throw TestFailure.assertion("truncated tag") }
                actual.append(b[i]); i += 1
            }
            guard i < b.count else { throw TestFailure.assertion("missing length") }
            var length = Int(b[i]); i += 1
            if length == 0x81 {
                guard i < b.count else { throw TestFailure.assertion("missing BER length") }
                length = Int(b[i]); i += 1
            }
            guard length <= b.count - i else { throw TestFailure.assertion("truncated value") }
            if actual == tag { return Data(b[i..<(i + length)]) }
            i += length
        }
        throw TestFailure.assertion("missing expected TLV")
    }
    struct Fixture {
        let box: ClockBox
        let connection: UUID
        let session: A.Session
        let cipher: A.Cipher
        let phone: Data
        init(until: TimeInterval = 100) throws {
            let clock = ClockBox(); let id = UUID()
            let s = try A.Session(material: material(clock, until: until), scope: scope(),
                                  connectionID: id, clock: { clock.read() })
            let versionStep = try s.receive(version, connectionID: id, scope: scope())
            try require(versionStep.outgoing.flags == 0 && versionStep.observation.phase == .awaitingReader,
                        "version transition")
            let step = try s.receive(readerFrame, connectionID: id, scope: scope())
            try require(step.observation.phase == .awaitingPeerProof && step.outgoing.flags == 0,
                        "reader transition")
            try require(step.outgoing.bytes.starts(with: [0x01, 0x01, 0, 0x01, 0]), "reply header")
            let payload = try value([0x01], in: Data(step.outgoing.bytes.dropFirst(5)))
            try require(payload.suffix(2) == Data([0x90, 0]), "response status")
            let inner = try value([0x77], in: Data(payload.dropLast(2)))
            let p = try value([0x9f, 0x3e], in: inner)
            try require(p.count == 8, "secure phone nonce length")
            try require(try value([0x5a], in: inner) == Data(repeating: 0, count: 8), "5A field")
            try require(try value([0x9f, 0x3b], in: inner) == Data(credential.suffix(16)), "credential suffix")
            try require(try value([0x9f, 0x05], in: inner) == credential, "credential field")
            let c = try A.Codec.derive(key: testKey, reader: reader, phone: p)
            let client = try value([0x73], in: inner)
            var expected = try A.Codec.proofTLV(0x9f36, counter)
            expected.append(try A.Codec.proofTLV(0x9f37, reader))
            try require(client.count == 32, "client proof length")
            try require(try c.decrypt(client) == expected, "client proof bytes")
            self.box = clock; self.connection = id; self.session = s; self.cipher = c; self.phone = p
        }
        func plainPeer(counter c: Data = BLEAuthenticationSmoke0921.counter, phone p: Data? = nil) throws -> Data {
            var b = try A.Codec.proofTLV(0x9f36, c)
            b.append(try A.Codec.proofTLV(0x9f3e, p ?? phone))
            b.append(try A.Codec.proofTLV(0x9f0a, Data((0..<32).map { UInt8($0) })))
            return b
        }
        func peer(_ plain: Data? = nil) throws -> A.Frame {
            let proofPlain = try plain ?? plainPeer()
            var b = Data([0x01, 0x01, 0x01, 0x47, 0x80, 0x80, 0, 0, 0x42, 0x77, 0x40])
            b.append(try cipher.encrypt(proofPlain))
            return A.Frame(flags: 0x10, bytes: b)
        }
        func send(_ frame: A.Frame) throws -> A.Step {
            try session.receive(frame, connectionID: connection, scope: scope())
        }
        func acceptedFrame(status: UInt8 = 0) throws -> A.Frame {
            A.Frame(flags: 0x18, bytes: try cipher.encrypt(Data([0x03, 0x02, 0x02, 0x01, status])))
        }
        func expectDeath(_ failure: A.Failure, _ body: () throws -> Void) throws {
            try expect(failure, body)
            try require(session.phase == .invalidated && !session.digitalKeyReady, "failure invalidates")
            try expect(.invalidated) { _ = try send(version) }
        }
    }

    static func algorithms() throws {
        // Public NIST SP 800-38A F.2.1 / F.2.2, AES-128 CBC, four blocks.
        let key = hex("2b7e151628aed2a6abf7158809cf4f3c")
        let iv = hex("000102030405060708090a0b0c0d0e0f")
        let plain = hex("6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e5130c81c46a35ce411e5fbc1191a0a52eff69f2445df4f9b17ad2b417be66c3710")
        let cipher = hex("7649abac8119b246cee98e9b12e9197d5086cb9b507219ee95db113a917678b273bed6b8e3c1743b7116e69e222295163ff1caa1681fac09120eca307586e1a7")
        try require(try A.Codec.cbc(key: key, iv: iv, input: plain, encrypt: true) == cipher, "NIST encryption")
        try require(try A.Codec.cbc(key: key, iv: iv, input: cipher, encrypt: false) == plain, "NIST decryption")
        for n in [0, 1, 15, 16, 17, 31, 32, 16_383, 16_384] {
            let data = Data((0..<n).map { UInt8($0 % 251) })
            let padded = A.Codec.pad(data)
            try require(padded.count == (n / 16 + 1) * 16, "padding boundary")
            try require(try A.Codec.unpad(padded) == data, "padding roundtrip")
        }
        for bad in [Data(), Data(repeating: 0, count: 16), Data([0x80]) + Data(repeating: 0, count: 31),
                    Data([0x81]) + Data(repeating: 0, count: 15), Data([0x80])] {
            try expect(.padding) { _ = try A.Codec.unpad(bad) }
        }
        let c = try A.Codec.derive(key: testKey, reader: reader, phone: Data(repeating: 0x12, count: 8))
        let maxCipher = try c.encrypt(Data(repeating: 0x33, count: 16_384))
        try require(maxCipher.count == 16_400, "maximum ciphertext")
        try expect(.size) { _ = try c.encrypt(Data(repeating: 0, count: 16_385)) }
        for bad in [Data(), Data(repeating: 0, count: 15), Data(repeating: 0, count: 16_416)] {
            try expect(.size) { _ = try c.decrypt(bad) }
        }
        try expect(.size) { _ = try A.Codec.derive(key: Data(), reader: reader, phone: Data(repeating: 0, count: 8)) }
        try require(try A.Codec.envelopeTLV([0x73], Data(repeating: 0, count: 127)).prefix(2) == Data([0x73, 0x7f]), "BER127")
        try require(try A.Codec.envelopeTLV([0x73], Data(repeating: 0, count: 128)).prefix(3) == Data([0x73, 0x81, 0x80]), "BER128")
        try require(try A.Codec.proofTLV(0x9f0a, Data(repeating: 0, count: 128)).prefix(3) == Data([0x9f, 0x0a, 0x80]), "proof raw length")
        try expect(.size) { _ = try A.Codec.envelopeTLV([0x73], Data(repeating: 0, count: 256)) }
    }

    static func handshake() throws {
        let f = try Fixture()
        let peer = try f.peer()
        try require(peer.bytes.count == 75, "64-byte peer cipher envelope")
        let final = try f.send(peer)
        try require(final.observation.phase == .awaitingPeerAcceptance && !final.observation.handshakeAccepted,
                    "proof alone is not acceptance")
        let payload = try value([0x01], in: Data(final.outgoing.bytes.dropFirst(5)))
        let finalCipher = try value([0x77], in: Data(payload.dropLast(2)))
        try require(finalCipher.count == 48, "final response length")
        var hashInput = try A.Codec.proofTLV(0x9f0a, Data((0..<32).map { UInt8($0) }))
        hashInput.append(try A.Codec.proofTLV(0x9f37, reader))
        try require(try f.cipher.decrypt(finalCipher) == Data(SHA256.hash(data: hashInput)), "final digest")
        let accepted = try f.send(f.acceptedFrame())
        try require(accepted.observation.phase == .peerProofAccepted && accepted.observation.handshakeAccepted,
                    "handshake accepted")
        try require(!accepted.observation.digitalKeyReady && !f.session.digitalKeyReady,
                    "peerProofAccepted cannot imply digitalKeyReady")
        try require(accepted.outgoing.flags == 0x08, "encrypted acceptance response flags")
        try require(try f.cipher.decrypt(accepted.outgoing.bytes) == Data([0x03, 0x02, 0, 0x01, 0, 0x02, 0x01, 0]),
                    "acceptance response bytes")
        _ = try f.session.checkValidity(connectionID: f.connection, scope: scope())
        try f.expectDeath(.wrongPhase) { _ = try f.send(peer) }
    }

    static func rejections() throws {
        do {
            let f = try Fixture(); var bad = counter; bad[0] ^= 1
            try f.expectDeath(.counterMismatch) { _ = try f.send(f.peer(f.plainPeer(counter: bad))) }
        }
        do {
            let f = try Fixture(); var bad = f.phone; bad[0] ^= 1
            try f.expectDeath(.nonceMismatch) { _ = try f.send(f.peer(f.plainPeer(phone: bad))) }
        }
        do {
            let f = try Fixture(); var bad = try f.plainPeer(); bad[0] ^= 1
            try f.expectDeath(.invalidProof) { _ = try f.send(f.peer(bad)) }
        }
        // Ciphertext stays 64 bytes, but decrypted plaintext is not 53 bytes.
        for size in [52, 54] {
            let f = try Fixture()
            try f.expectDeath(.invalidProof) { _ = try f.send(f.peer(Data(repeating: 0x44, count: size))) }
        }
        do {
            let f = try Fixture(); let b = try f.peer().bytes
            try f.expectDeath(.malformedMessage) { _ = try f.send(A.Frame(flags: 0x10, bytes: Data(b.dropLast()))) }
        }
        do {
            let f = try Fixture(); let peer = try f.peer(); _ = try f.send(peer)
            try f.expectDeath(.wrongPhase) { _ = try f.send(peer) }
        }
        do {
            let f = try Fixture()
            try f.expectDeath(.wrongPhase) { _ = try f.send(f.acceptedFrame()) }
        }
        do {
            let f = try Fixture()
            try f.expectDeath(.wrongPhase) { _ = try f.send(version) }
        }
        do {
            let f = try Fixture(); _ = try f.send(f.peer())
            try f.expectDeath(.peerRejected) { _ = try f.send(f.acceptedFrame(status: 1)) }
        }
        do {
            let f = try Fixture(); _ = try f.send(f.peer())
            let malformed = try f.cipher.encrypt(Data([0x03, 0x02, 0x02, 0x01, 0, 0]))
            try f.expectDeath(.invalidProof) { _ = try f.send(A.Frame(flags: 0x18, bytes: malformed)) }
        }
        do {
            let f = try Fixture(); _ = try f.send(f.peer()); let accepted = try f.acceptedFrame()
            _ = try f.send(accepted)
            try f.expectDeath(.wrongPhase) { _ = try f.send(accepted) }
        }
        do {
            let f = try Fixture(); _ = try f.send(f.peer())
            try f.expectDeath(.malformedMessage) {
                _ = try f.send(A.Frame(flags: 0x08, bytes: f.acceptedFrame().bytes))
            }
        }
        do {
            let f = try Fixture()
            try f.expectDeath(.connectionMismatch) {
                _ = try f.session.receive(f.peer(), connectionID: UUID(), scope: scope())
            }
        }
        do {
            let f = try Fixture()
            try f.expectDeath(.scopeMismatch) {
                _ = try f.session.receive(f.peer(), connectionID: f.connection, scope: scope(vehicle: "other"))
            }
        }
        do {
            let f = try Fixture(); f.box.monotonic = 108
            try f.expectDeath(.deadlineExceeded) { _ = try f.send(f.peer()) }
        }
        do {
            let f = try Fixture(until: 1); f.box.wall = f.box.wall.addingTimeInterval(1)
            try f.expectDeath(.materialExpired) { _ = try f.send(f.peer()) }
        }
        do {
            let f = try Fixture(); f.box.monotonic = 99
            try f.expectDeath(.clockRollback) { _ = try f.send(f.peer()) }
        }
        do {
            let f = try Fixture(); f.box.wall = f.box.wall.addingTimeInterval(-1)
            try f.expectDeath(.clockRollback) { _ = try f.send(f.peer()) }
        }
        for nonfinite in [TimeInterval.nan, TimeInterval.infinity, -TimeInterval.infinity] {
            let f = try Fixture(); f.box.monotonic = nonfinite
            try f.expectDeath(.invalidTime) { _ = try f.send(f.peer()) }
        }
        do {
            let f = try Fixture(); f.box.wall = Date(timeIntervalSince1970: .nan)
            try f.expectDeath(.invalidTime) { _ = try f.send(f.peer()) }
        }
        do {
            let f = try Fixture(); f.session.invalidate(); f.session.invalidate()
            try expect(.invalidated) { _ = try f.send(f.peer()) }
        }
        // Bounds are [validFrom, validUntil); equal monotonic times are allowed.
        do {
            let box = ClockBox(); let id = UUID()
            let s = try A.Session(material: material(box, from: 0), scope: scope(), connectionID: id,
                                  clock: { box.read() })
            _ = try s.receive(version, connectionID: id, scope: scope())
            try require(s.phase == .awaitingReader, "validFrom inclusive and equal clock")
        }
        do {
            let box = ClockBox()
            try expect(.materialNotYetValid) {
                _ = try A.Session(material: material(box, from: 1), scope: scope(), connectionID: UUID(), clock: { box.read() })
            }
            try expect(.materialExpired) {
                _ = try A.Session(material: material(box, until: 0), scope: scope(), connectionID: UUID(), clock: { box.read() })
            }
            try expect(.scopeMismatch) {
                _ = try A.Session(material: material(box), scope: scope(vehicle: "other"), connectionID: UUID(), clock: { box.read() })
            }
        }
        // Idle checks also invalidate, including after a successful handshake.
        do {
            let f = try Fixture(); _ = try f.send(f.peer()); _ = try f.send(f.acceptedFrame())
            f.box.monotonic = 108
            try f.expectDeath(.deadlineExceeded) {
                _ = try f.session.checkValidity(connectionID: f.connection, scope: scope())
            }
        }
        // The second check must prevent returning a crypto result past deadline.
        do {
            let box = ClockBox(); let id = UUID(); var reads = 0
            let s = try A.Session(material: material(box), scope: scope(), connectionID: id, clock: {
                reads += 1
                if reads == 3 { box.monotonic = 108 }
                return box.read()
            })
            try expect(.deadlineExceeded) { _ = try s.receive(version, connectionID: id, scope: scope()) }
            try require(s.phase == .invalidated, "post-processing timeout invalidates")
        }
    }
    static func main() throws {
        try algorithms(); try handshake(); try rejections()
        print("PASS: \(checks) offline checks; NIST CBC, synthetic proofs and session guards. No key/token output.")
    }
}
