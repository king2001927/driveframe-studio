import Foundation
import CommonCrypto
import CryptoKit
import Security
import Darwin

/// Offline, connection-scoped handshake only. No command, transport, storage,
/// server authorization, signed-time or post-auth initialization API.
public enum BLEOfflineAuth0921 {
    public enum Failure: Error, Equatable {
        case invalidated, scopeMismatch, connectionMismatch, invalidMaterial
        case invalidTime, clockRollback, deadlineExceeded, materialNotYetValid, materialExpired
        case wrongPhase, malformedMessage, size, padding, crypto, entropy
        case invalidProof, counterMismatch, nonceMismatch, peerRejected
    }

    /// Opaque identifiers validated by the caller against its authorization chain.
    /// Comparing these strings binds a session; it does not verify their provenance.
    public struct Scope: Equatable {
        public let tag: String
        public let providerSessionID: UUID
        public let accountID: String
        public let vehicleID: String
        public let deviceID: String
        public init(tag: String, providerSessionID: UUID, accountID: String,
                    vehicleID: String, deviceID: String) {
            self.tag = tag; self.providerSessionID = providerSessionID
            self.accountID = accountID; self.vehicleID = vehicleID; self.deviceID = deviceID
        }
        fileprivate var isValid: Bool {
            !tag.isEmpty && !accountID.isEmpty && !vehicleID.isEmpty && !deviceID.isEmpty
        }
    }

    /// Construct only after ALL account/vehicle/device/provider bindings and
    /// material provenance have been checked upstream. There is no default key.
    public struct Material: CustomStringConvertible, CustomDebugStringConvertible {
        public let scope: Scope
        public let validFrom: Date
        public let validUntil: Date
        fileprivate let key: Data
        fileprivate let credential: Data
        fileprivate let counter: Data
        public init(scope: Scope, key: Data, credential: Data, counter: Data,
                    validFrom: Date, validUntil: Date) {
            self.scope = scope; self.key = key; self.credential = credential
            self.counter = counter; self.validFrom = validFrom; self.validUntil = validUntil
        }
        public var description: String { "BLEOfflineAuth0921.Material(<redacted>)" }
        public var debugDescription: String { description }
    }

    public struct TimeSample {
        public let wall: Date
        public let monotonic: TimeInterval
        public init(wall: Date, monotonic: TimeInterval) {
            self.wall = wall; self.monotonic = monotonic
        }
        /// Continuous monotonic time includes device sleep (iOS 15 / macOS).
        public static func system() -> TimeSample {
            var info = mach_timebase_info_data_t()
            guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom != 0 else {
                return TimeSample(wall: Date(), monotonic: .nan)
            }
            let seconds = Double(mach_continuous_time()) * Double(info.numer)
                / Double(info.denom) / 1_000_000_000
            return TimeSample(wall: Date(), monotonic: seconds)
        }
    }

    public struct Frame {
        public let flags: UInt8
        public let bytes: Data
        public init(flags: UInt8, bytes: Data) { self.flags = flags; self.bytes = bytes }
    }
    public enum Phase: Equatable {
        case awaitingVersion, awaitingReader, awaitingPeerProof, awaitingPeerAcceptance
        case peerProofAccepted, invalidated
    }
    public struct Observation {
        public let phase: Phase
        public var handshakeAccepted: Bool { phase == .peerProofAccepted }
        /// Deliberately cannot be promoted to ready by a peer proof.
        public var digitalKeyReady: Bool { false }
    }
    public struct Step {
        public let outgoing: Frame
        public let observation: Observation
    }

    /// A reference type prevents copying/forking a live state machine. Calls are
    /// serialized. The supplied clock must be trusted, non-reentrant, and return
    /// coherent samples; overriding it is intended for deterministic offline tests.
    public final class Session {
        private let lock = NSLock()
        private let connectionID: UUID
        private let scope: Scope
        private let clock: () -> TimeSample
        private let deadline: TimeInterval
        private let validFrom: Date
        private let validUntil: Date
        private var lastTime: TimeSample
        private var material: Material?
        private var cipher: Cipher?
        private var reader: Data?
        private var phone: Data?
        private var state: Phase = .awaitingVersion

        public init(material: Material, scope: Scope, connectionID: UUID,
                    clock: @escaping () -> TimeSample = { TimeSample.system() }) throws {
            let now = clock()
            guard material.scope == scope else { throw Failure.scopeMismatch }
            guard scope.isValid, material.key.count == 16, material.counter.count == 4,
                  material.credential.count == 137,
                  material.validFrom.timeIntervalSince1970.isFinite,
                  material.validUntil.timeIntervalSince1970.isFinite,
                  material.validFrom < material.validUntil else { throw Failure.invalidMaterial }
            guard now.wall.timeIntervalSince1970.isFinite, now.monotonic.isFinite,
                  now.monotonic >= 0, (now.monotonic + 8).isFinite,
                  now.monotonic + 8 > now.monotonic else { throw Failure.invalidTime }
            guard now.wall >= material.validFrom else { throw Failure.materialNotYetValid }
            guard now.wall < material.validUntil else { throw Failure.materialExpired }
            self.connectionID = connectionID; self.scope = scope; self.clock = clock
            self.material = material; self.validFrom = material.validFrom
            self.validUntil = material.validUntil; self.lastTime = now
            // One absolute eight-second budget; no packet can extend it.
            self.deadline = now.monotonic + 8
            self.phone = try Codec.secureNonce()
        }

        /// Diagnostic phase only. It is not a fresh authorization/validity token.
        public var phase: Phase {
            lock.lock(); defer { lock.unlock() }; return state
        }
        public var digitalKeyReady: Bool { false }

        /// Call while idle to apply timeout/expiry. No timer or background work.
        /// Observations describe this check only and must not authorize commands.
        public func checkValidity(connectionID: UUID, scope: Scope) throws -> Observation {
            lock.lock(); defer { lock.unlock() }
            do {
                try guardContext(connectionID: connectionID, scope: scope)
                return Observation(phase: state)
            } catch { invalidateLocked(); throw error }
        }

        public func invalidate() {
            lock.lock(); defer { lock.unlock() }; invalidateLocked()
        }

        public func receive(_ incoming: Frame, connectionID: UUID, scope: Scope) throws -> Step {
            lock.lock(); defer { lock.unlock() }
            do {
                try guardContext(connectionID: connectionID, scope: scope)
                let outgoing = try advance(incoming)
                // Check again after crypto/serialization: never return a late result.
                try guardContext(connectionID: connectionID, scope: scope)
                return Step(outgoing: outgoing, observation: Observation(phase: state))
            } catch { invalidateLocked(); throw error }
        }

        private func guardContext(connectionID: UUID, scope: Scope) throws {
            guard state != .invalidated else { throw Failure.invalidated }
            guard self.connectionID == connectionID else { throw Failure.connectionMismatch }
            guard self.scope == scope else { throw Failure.scopeMismatch }
            let now = clock()
            guard now.wall.timeIntervalSince1970.isFinite, now.monotonic.isFinite,
                  now.monotonic >= 0 else { throw Failure.invalidTime }
            guard now.monotonic >= lastTime.monotonic, now.wall >= lastTime.wall else {
                throw Failure.clockRollback
            }
            guard now.monotonic < deadline else { throw Failure.deadlineExceeded }
            guard now.wall >= validFrom else { throw Failure.materialNotYetValid }
            guard now.wall < validUntil else { throw Failure.materialExpired }
            lastTime = now
        }

        private func invalidateLocked() {
            state = .invalidated
            material = nil; cipher = nil; reader = nil; phone = nil
            // Dropping Data is not a claim of secure zeroization or of erasing
            // caller-owned copies. Swift/CryptoKit may retain temporary copies.
        }

        private func advance(_ incoming: Frame) throws -> Frame {
            // Recognizable messages for another stage are ordering failures.
            let expected: Phase?
            if incoming.flags == 0x10 && incoming.bytes.count == 8 &&
                incoming.bytes.starts(with: [0x02, 0x08, 0x01, 0x04]) {
                expected = .awaitingVersion
            } else if incoming.flags == 0x10 && incoming.bytes.count == 43 &&
                incoming.bytes.starts(with: [0x01, 0x01, 0x01, 0x27]) {
                expected = .awaitingReader
            } else if incoming.flags == 0x10 && incoming.bytes.count == 75 &&
                incoming.bytes.starts(with: [0x01, 0x01, 0x01, 0x47]) {
                expected = .awaitingPeerProof
            } else if incoming.flags == 0x18 {
                expected = .awaitingPeerAcceptance
            } else { expected = nil }
            if let expected = expected, expected != state { throw Failure.wrongPhase }
            switch state {
            case .awaitingVersion:
                guard incoming.flags == 0x10, incoming.bytes.count == 8,
                      incoming.bytes.starts(with: [0x02, 0x08, 0x01, 0x04]) else {
                    throw Failure.malformedMessage
                }
                state = .awaitingReader
                return Frame(flags: 0, bytes: Data([0x02, 0x08, 0x00, 0x01, 0x00, 0x01, 0x02, 0x01, 0x00]))
            case .awaitingReader:
                let b = [UInt8](incoming.bytes)
                guard incoming.flags == 0x10, b.count == 43,
                      Array(b.prefix(12)) == [0x01, 0x01, 0x01, 0x27, 0x80, 0xca, 0, 0, 0x22, 0x9f, 0x1e, 0x14],
                      Array(b[32..<35]) == [0x9f, 0x37, 0x08] else { throw Failure.malformedMessage }
                // b[12..<32] is opaque, NOT a verified vehicle/device identity.
                guard let m = material, let p = phone else { throw Failure.invalidated }
                let r = Data(b[35..<43])
                let derived = try Codec.derive(key: m.key, reader: r, phone: p)
                let client = try Codec.clientProof(counter: m.counter, reader: r, cipher: derived)
                let reply = try Codec.readerReply(credential: m.credential, phone: p, proof: client)
                reader = r; cipher = derived; state = .awaitingPeerProof
                return Frame(flags: 0, bytes: reply)
            case .awaitingPeerProof:
                guard incoming.flags == 0x10, incoming.bytes.count == 75,
                      incoming.bytes.starts(with: [0x01, 0x01, 0x01, 0x47, 0x80, 0x80, 0, 0, 0x42, 0x77, 0x40]) else {
                    throw Failure.malformedMessage
                }
                guard let m = material, let p = phone, let r = reader, let c = cipher else {
                    throw Failure.invalidated
                }
                let final = try Codec.finalResponse(peerCipher: Data(incoming.bytes.dropFirst(11)),
                                                    counter: m.counter, reader: r, phone: p, cipher: c)
                var payload = try Codec.envelopeTLV([0x77], final)
                payload.append(contentsOf: [0x90, 0x00])
                let reply = try Codec.response(payload)
                state = .awaitingPeerAcceptance
                return Frame(flags: 0, bytes: reply)
            case .awaitingPeerAcceptance:
                guard incoming.flags == 0x18, incoming.bytes.count == 16 else {
                    throw Failure.malformedMessage
                }
                guard let c = cipher else { throw Failure.invalidated }
                let plain = try c.decrypt(incoming.bytes)
                try Codec.peerAcceptance(plaintext: plain, flags: incoming.flags)
                let reply = try c.encrypt(Data([0x03, 0x02, 0, 0x01, 0, 0x02, 0x01, 0]))
                state = .peerProofAccepted
                // No cipher/key export, signed-time or post-auth continuation.
                material = nil; cipher = nil; reader = nil; phone = nil
                return Frame(flags: 0x08, bytes: reply)
            case .peerProofAccepted:
                throw Failure.wrongPhase
            case .invalidated:
                throw Failure.invalidated
            }
        }
    }

    // Internal primitives are visible to the same-module smoke executable only;
    // the public API never accepts an arbitrary encryption/decryption request.
    struct Cipher {
        let key: Data
        let iv: Data
        func encrypt(_ plain: Data) throws -> Data {
            guard plain.count <= 16_384 else { throw Failure.size }
            return try Codec.cbc(key: key, iv: iv, input: Codec.pad(plain), encrypt: true)
        }
        func decrypt(_ ciphertext: Data) throws -> Data {
            guard !ciphertext.isEmpty, ciphertext.count % 16 == 0,
                  ciphertext.count <= 16_400 else { throw Failure.size }
            return try Codec.unpad(Codec.cbc(key: key, iv: iv, input: ciphertext, encrypt: false))
        }
    }

    enum Codec {
        static func secureNonce() throws -> Data {
            var bytes = [UInt8](repeating: 0, count: 8)
            let status = bytes.withUnsafeMutableBytes {
                SecRandomCopyBytes(kSecRandomDefault, $0.count, $0.baseAddress!)
            }
            guard status == errSecSuccess else { throw Failure.entropy }
            return Data(bytes)
        }
        static func cbc(key: Data, iv: Data, input: Data, encrypt: Bool) throws -> Data {
            guard key.count == kCCKeySizeAES128, iv.count == kCCBlockSizeAES128,
                  !input.isEmpty, input.count % kCCBlockSizeAES128 == 0,
                  input.count <= 16_400 else { throw Failure.size }
            let capacity = input.count
            var output = [UInt8](repeating: 0, count: capacity)
            var written = 0
            let status: CCCryptorStatus = key.withUnsafeBytes { keyBytes in
                iv.withUnsafeBytes { ivBytes in
                    input.withUnsafeBytes { inputBytes in
                        output.withUnsafeMutableBytes { outputBytes in
                            CCCrypt(CCOperation(encrypt ? kCCEncrypt : kCCDecrypt),
                                    CCAlgorithm(kCCAlgorithmAES), CCOptions(0),
                                    keyBytes.baseAddress!, kCCKeySizeAES128,
                                    ivBytes.baseAddress!, inputBytes.baseAddress!, input.count,
                                    outputBytes.baseAddress!, capacity, &written)
                        }
                    }
                }
            }
            guard status == kCCSuccess, written == input.count else { throw Failure.crypto }
            return Data(output.prefix(written))
        }
        static func pad(_ plain: Data) -> Data {
            var result = plain
            result.append(0x80)
            result.append(contentsOf: repeatElement(UInt8(0), count: (16 - result.count % 16) % 16))
            return result
        }
        static func unpad(_ padded: Data) throws -> Data {
            let b = [UInt8](padded)
            guard !b.isEmpty, b.count % 16 == 0 else { throw Failure.padding }
            var i = b.count
            while i > 0 && b[i - 1] == 0 { i -= 1 }
            guard i > 0, b[i - 1] == 0x80, b.count - i + 1 <= 16 else { throw Failure.padding }
            return Data(b.prefix(i - 1))
        }
        static func proofTLV(_ tag: UInt16, _ value: Data) throws -> Data {
            guard value.count <= 255 else { throw Failure.size }
            var result = Data([UInt8(tag >> 8), UInt8(truncatingIfNeeded: tag), UInt8(value.count)])
            result.append(value)
            return result
        }
        static func envelopeTLV(_ tag: [UInt8], _ value: Data) throws -> Data {
            guard !tag.isEmpty, value.count <= 255 else { throw Failure.size }
            var result = Data(tag)
            if value.count > 127 { result.append(0x81) }
            result.append(UInt8(value.count)); result.append(value)
            return result
        }
        static func equal(_ a: Data, _ b: Data) -> Bool {
            guard a.count == b.count else { return false }
            var delta: UInt8 = 0
            for (x, y) in zip(a, b) { delta |= x ^ y }
            return delta == 0
            // No claim of compiler-enforced constant-time execution.
        }
        static func derive(key: Data, reader: Data, phone: Data) throws -> Cipher {
            guard key.count == 16, reader.count == 8, phone.count == 8 else { throw Failure.size }
            var iv = reader; iv.append(phone)
            let derived = try cbc(key: key, iv: Data(repeating: 0, count: 16),
                                  input: pad(iv), encrypt: true)
            guard derived.count == 32 else { throw Failure.crypto }
            return Cipher(key: Data(derived.suffix(16)), iv: iv)
        }
        static func clientProof(counter: Data, reader: Data, cipher: Cipher) throws -> Data {
            guard counter.count == 4, reader.count == 8 else { throw Failure.size }
            var plain = try proofTLV(0x9f36, counter)
            plain.append(try proofTLV(0x9f37, reader))
            let result = try cipher.encrypt(plain)
            guard result.count == 32 else { throw Failure.crypto }
            return result
        }
        static func finalResponse(peerCipher: Data, counter: Data, reader: Data,
                                  phone: Data, cipher: Cipher) throws -> Data {
            guard peerCipher.count == 64, counter.count == 4,
                  reader.count == 8, phone.count == 8 else { throw Failure.size }
            let p = [UInt8](try cipher.decrypt(peerCipher))
            guard p.count == 53, Array(p[0..<3]) == [0x9f, 0x36, 0x04],
                  Array(p[7..<10]) == [0x9f, 0x3e, 0x08],
                  Array(p[18..<21]) == [0x9f, 0x0a, 0x20] else { throw Failure.invalidProof }
            guard equal(Data(p[3..<7]), counter) else { throw Failure.counterMismatch }
            guard equal(Data(p[10..<18]), phone) else { throw Failure.nonceMismatch }
            var hashInput = try proofTLV(0x9f0a, Data(p[21..<53]))
            hashInput.append(try proofTLV(0x9f37, reader))
            let result = try cipher.encrypt(Data(SHA256.hash(data: hashInput)))
            guard result.count == 48 else { throw Failure.crypto }
            return result
        }
        static func peerAcceptance(plaintext: Data, flags: UInt8) throws {
            guard flags == 0x18, plaintext.count == 5,
                  plaintext.starts(with: [0x03, 0x02, 0x02, 0x01]) else { throw Failure.invalidProof }
            guard plaintext == Data([0x03, 0x02, 0x02, 0x01, 0x00]) else { throw Failure.peerRejected }
        }
        static func response(_ payload: Data) throws -> Data {
            var result = Data([0x01, 0x01, 0, 0x01, 0])
            result.append(try envelopeTLV([0x01], payload))
            return result
        }
        static func readerReply(credential: Data, phone: Data, proof: Data) throws -> Data {
            guard credential.count == 137, phone.count == 8, proof.count == 32 else { throw Failure.size }
            // Old stored handshake evidence: 5A=8 zero bytes, then credential
            // suffix16 / phone nonce / opaque full credential / client proof.
            var inner = try envelopeTLV([0x5a], Data(repeating: 0, count: 8))
            inner.append(try envelopeTLV([0x9f, 0x3b], Data(credential.suffix(16))))
            inner.append(try envelopeTLV([0x9f, 0x3e], phone))
            inner.append(try envelopeTLV([0x9f, 0x05], credential))
            inner.append(try envelopeTLV([0x73], proof))
            var payload = try envelopeTLV([0x77], inner)
            payload.append(contentsOf: [0x90, 0])
            return try response(payload)
        }
    }
}
