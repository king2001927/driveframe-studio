import Foundation

// Offline, synthetic inputs only. Compile with the three Foundation-only sources:
// swiftc -parse-as-library Sources/BLESecurityContext.swift Sources/BLEDiscoveryPolicy.swift Sources/BridgeRequestRegistry.swift Tests/BLELifecycleSmoke.swift -o /tmp/BLELifecycleSmoke
@main
struct BLELifecycleSmoke {
    static var checks = 0
    static func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        checks += 1
        if try !condition() {
            throw NSError(domain: "OfflineLifecycleTest", code: checks,
                          userInfo: [NSLocalizedDescriptionKey: label])
        }
    }
    static func expectFailure(_ expected: BLESecurityContext.Failure, _ label: String,
                              _ operation: () throws -> Void) throws {
        var matched = false
        do { try operation() }
        catch BLESecurityContext.Failure.invalidContext {
            if case .invalidContext = expected { matched = true }
        } catch BLESecurityContext.Failure.expiredContext {
            if case .expiredContext = expected { matched = true }
        } catch { throw error }
        try require(matched, label)
    }
    final class Clock {
        var wall = Date(timeIntervalSince1970: 1_700_000_000)
        var tick: TimeInterval = 1_000
        func context() -> BLESecurityContext {
            BLESecurityContext(clock: { self.wall }, uptime: { self.tick })
        }
    }
    static let account = String(repeating: "1", count: 64)
    static let vehicle = String(repeating: "2", count: 64)
    static let otherVehicle = String(repeating: "3", count: 64)

    static func expiryChecks() throws {
        let time = Clock(), context = time.context()
        let expiry = time.wall.addingTimeInterval(30)
        try require(try context.update(account: account, vehicle: vehicle, expiresAt: expiry), "initial binding")
        try require(context.generation == 1 && context.expiresAt == expiry, "initial generation and expiry")
        time.wall = expiry.addingTimeInterval(-0.25)
        try require(!context.expireIfNeeded(), "wall clock just before expiry remains valid")
        time.wall = expiry
        try require(context.expireIfNeeded(), "wall clock exact expiry invalidates")
        try require(context.scope == nil && context.expiresAt == nil && context.generation == 2, "expiry clears scope and increments generation once")
        try require(context.state == "accountRequired", "expired state requires account")
        try require(!context.expireIfNeeded() && context.generation == 2, "repeated expiry is idempotent")
        try expectFailure(.expiredContext, "expiry equal to now rejected on update") {
            _ = try context.update(account: account, vehicle: vehicle, expiresAt: expiry)
        }
        try require(context.scope == nil && context.generation == 2, "rejected expired binding stays empty")

        let monotonic = Clock(), bound = monotonic.context()
        let end = monotonic.wall.addingTimeInterval(30)
        _ = try bound.update(account: account, vehicle: vehicle, expiresAt: end)
        monotonic.wall = monotonic.wall.addingTimeInterval(10)
        monotonic.tick += 10
        try require(!(try bound.update(account: account, vehicle: vehicle, expiresAt: end)), "same scope and expiry is idempotent")
        try require(bound.generation == 1 && bound.expiresAt == end, "duplicate preserves generation and public expiry")
        monotonic.wall = monotonic.wall.addingTimeInterval(-120)
        monotonic.tick = 1_029.75
        try require(!bound.expireIfNeeded(), "wall rollback leaves valid pre-deadline scope")
        try require(!(try bound.update(account: account, vehicle: vehicle, expiresAt: end)), "duplicate after rollback remains idempotent")
        try require(bound.generation == 1 && bound.expiresAt == end, "rollback duplicate does not change binding")
        monotonic.tick = 1_030
        try require(bound.expireIfNeeded(), "rollback and duplicate cannot extend exact monotonic deadline")
        try require(bound.scope == nil && bound.expiresAt == nil && bound.generation == 2, "monotonic expiry clears binding once")

        let overdue = Clock(), repeated = overdue.context()
        let repeatedEnd = overdue.wall.addingTimeInterval(5)
        _ = try repeated.update(account: account, vehicle: vehicle, expiresAt: repeatedEnd)
        overdue.tick += 5
        overdue.wall = overdue.wall.addingTimeInterval(-60)
        try expectFailure(.expiredContext, "duplicate at elapsed monotonic deadline cannot revive scope") {
            _ = try repeated.update(account: account, vehicle: vehicle, expiresAt: repeatedEnd)
        }
        try require(repeated.scope == nil && repeated.generation == 2, "failed duplicate clears expired scope")
    }

    static func contextChecks() throws {
        let time = Clock(), context = time.context()
        let expiry = time.wall.addingTimeInterval(60)
        _ = try context.update(account: account, vehicle: vehicle, expiresAt: expiry)
        try expectFailure(.invalidContext, "missing expiry rejected") {
            _ = try context.update(account: account, vehicle: vehicle)
        }
        try require(context.scope == nil && context.expiresAt == nil && context.generation == 2, "missing expiry clears prior binding")
        try require(context.state == "accountRequired" && !context.expireIfNeeded(), "missing expiry removes deadline")
        try expectFailure(.invalidContext, "missing expiry on empty context rejected") {
            _ = try context.update(account: account, vehicle: vehicle)
        }
        try require(context.generation == 2, "empty invalid update does not advance generation")
        try require(try context.update(account: account, vehicle: vehicle, expiresAt: expiry), "rebind after invalidation")
        try require(context.generation == 3, "rebind advances generation")
        try require(try context.update(account: account, vehicle: otherVehicle, expiresAt: expiry), "vehicle switch changes context")
        try require(context.generation == 4 && context.scope?.vehicleFingerprint == otherVehicle, "vehicle switch changes generation and scope")
        try require(context.scope?.accountFingerprint == account, "vehicle switch retains account fingerprint")
        try require(!(try context.update(account: account, vehicle: otherVehicle, expiresAt: expiry)) && context.generation == 4, "same vehicle remains idempotent")
        try require(try context.update(account: nil, vehicle: nil), "logout clears active context without expiry")
        try require(context.scope == nil && context.expiresAt == nil && context.generation == 5, "logout clears identity and advances generation")
        try require(!(try context.update(account: nil, vehicle: nil)) && context.generation == 5, "repeated logout is idempotent")
        time.tick += 120
        time.wall = expiry.addingTimeInterval(120)
        try require(!context.expireIfNeeded() && context.generation == 5, "logout removes pending expiry")
        let status = context.publicStatus()
        try require(status["contextBound"] as? Bool == false && status["authorizationState"] as? String == "accountRequired", "logout public binding state")
        try require(status["authenticated"] as? Bool == false && status["digitalKeyReady"] as? Bool == false && status["keyStored"] as? Bool == false, "context never grants key authorization")
    }

    static func discoveryChecks() throws {
        try require(BLEDiscoveryPolicy.signal(127) == nil, "RSSI 127 means unknown")
        try require(BLEDiscoveryPolicy.signal(-128) == nil && BLEDiscoveryPolicy.signal(21) == nil, "out-of-range RSSI rejected")
        try require(BLEDiscoveryPolicy.signal(-127) == -127 && BLEDiscoveryPolicy.signal(20) == 20, "RSSI bounds accepted")
        try require(BLEDiscoveryPolicy.smoothed(127, previous: nil) == nil, "unknown initial RSSI stays unknown")
        try require(BLEDiscoveryPolicy.smoothed(-60, previous: nil) == -60, "first valid RSSI seeds smoothing")
        try require(BLEDiscoveryPolicy.smoothed(127, previous: -70) == -70, "unknown sample preserves previous RSSI")
        try require(BLEDiscoveryPolicy.smoothed(-60, previous: -80) == -74, "RSSI smoothing uses 70 percent prior and 30 percent sample")
        try require(BLEDiscoveryPolicy.smoothed(-61, previous: -80) == -74, "RSSI smoothing rounds to nearest integer")
        try require(BLEDiscoveryPolicy.smoothed(-80, previous: -60) == -66, "RSSI smoothing follows weakening signal")

        typealias Row = (id: String, rssi: Int?)
        let rows: [Row] = [("unknown", nil), ("b", -60), ("weak", -90), ("a", -60), ("strong", -40)]
        func sortedIDs(_ selected: String?) -> [String] {
            rows.sorted {
                BLEDiscoveryPolicy.orderedBefore(id: $0.id, rssi: $0.rssi, selected: selected,
                                                 otherID: $1.id, otherRSSI: $1.rssi)
            }.map { $0.id }
        }
        try require(sortedIDs(nil) == ["strong", "a", "b", "weak", "unknown"], "sort by known RSSI then strength then ID")
        try require(sortedIDs("unknown") == ["unknown", "strong", "a", "b", "weak"], "selected unknown RSSI sorts first")
        try require(sortedIDs("weak") == ["weak", "strong", "a", "b", "unknown"], "selected weak RSSI sorts first")
        try require(sortedIDs("absent") == sortedIDs(nil), "missing selection preserves signal order")
        try require(BLEDiscoveryPolicy.orderedBefore(id: "a", rssi: nil, selected: nil, otherID: "b", otherRSSI: nil), "unknown RSSI ties use ID")
        try require(!BLEDiscoveryPolicy.orderedBefore(id: "b", rssi: -60, selected: nil, otherID: "a", otherRSSI: -60), "equal RSSI tie is directional")
        try require(!BLEDiscoveryPolicy.orderedBefore(id: "same", rssi: nil, selected: "same", otherID: "same", otherRSSI: nil), "sorting is irreflexive")

        try require(BLEDiscoveryPolicy.age(lastSeen: 100, now: 112.5) == 12.5, "age preserves fractional seconds")
        try require(BLEDiscoveryPolicy.age(lastSeen: 100, now: 100) == 0, "age at observation is zero")
        try require(BLEDiscoveryPolicy.age(lastSeen: 101, now: 100) == 0, "future observation age clamps to zero")
        try require(BLEDiscoveryPolicy.age(lastSeen: .nan, now: 100) == .infinity, "invalid observation has infinite age")
        try require(BLEDiscoveryPolicy.age(lastSeen: 100, now: .infinity) == .infinity, "invalid current time has infinite age")
        try require(BLEDiscoveryPolicy.canConnect(lastSeen: 100, now: 100), "fresh observation can connect")
        try require(BLEDiscoveryPolicy.canConnect(lastSeen: 100, now: 124.999), "observation before 25 seconds can connect")
        try require(BLEDiscoveryPolicy.canConnect(lastSeen: 100, now: 125), "exact 25-second threshold is inclusive")
        try require(!BLEDiscoveryPolicy.canConnect(lastSeen: 100, now: 125.001), "observation beyond 25 seconds rejected")
        try require(!BLEDiscoveryPolicy.canConnect(lastSeen: 101, now: 100), "future observation cannot connect despite zero age")
        try require(!BLEDiscoveryPolicy.canConnect(lastSeen: .nan, now: 100), "invalid observation cannot connect")
        try require(!BLEDiscoveryPolicy.canConnect(lastSeen: 100, now: .infinity), "invalid current time cannot connect")

        // Every absent, single, or duplicate characteristic combination: 27 checks.
        for pairing in 0...2 {
            for writer in 0...2 {
                for receiver in 0...2 {
                    let shape = BLEDiscoveryPolicy.serviceShape(pairing: pairing, writer: writer, receiver: receiver)
                    let label = "GATT counts pairing=\(pairing) writer=\(writer) receiver=\(receiver)"
                    if pairing == 0 && writer == 0 && receiver == 0 {
                        if case .empty = shape { try require(true, label) }
                        else { try require(false, label + " must be empty") }
                    } else if pairing == 1 && writer == 1 && receiver == 1 {
                        if case .complete = shape { try require(true, label) }
                        else { try require(false, label + " must be complete") }
                    } else {
                        if case .partial = shape { try require(true, label) }
                        else { try require(false, label + " must be partial, including duplicates") }
                    }
                }
            }
        }
    }

    static func registered(_ key: String, in registry: inout BridgeRequestRegistry,
                           maximum: Int = 8) throws -> UUID {
        let identity = registry.begin(key, maximum: maximum)
        try require(identity != nil, "begin accepted: \(key)")
        guard let result = identity else {
            throw NSError(domain: "OfflineLifecycleTest", code: checks,
                          userInfo: [NSLocalizedDescriptionKey: "missing request identity"])
        }
        return result
    }
    static func requestChecks() throws {
        var registry = BridgeRequestRegistry()
        try require(registry.count == 0, "registry starts empty")
        try require(registry.begin("") == nil && registry.count == 0, "empty key rejected without insertion")
        try require(registry.begin(String(repeating: "x", count: 129)) == nil, "129-byte key rejected")
        try require(registry.begin(String(repeating: "é", count: 65)) == nil, "key bound is UTF-8 bytes")
        try require(registry.begin("zero", maximum: 0) == nil, "zero capacity rejects begin")
        try require(registry.begin("negative", maximum: -1) == nil && registry.count == 0, "negative capacity rejects begin")
        let asciiKey = String(repeating: "x", count: 128)
        let asciiID = try registered(asciiKey, in: &registry)
        try require(registry.finish(asciiKey, identity: asciiID) && registry.count == 0, "128-byte key accepted and completed")
        let unicodeKey = String(repeating: "é", count: 64)
        let unicodeID = try registered(unicodeKey, in: &registry)
        try require(registry.finish(unicodeKey, identity: unicodeID), "128-byte Unicode key accepted")

        let original = try registered("request", in: &registry)
        try require(registry.begin("request") == nil && registry.count == 1, "duplicate key rejected without replacing identity")
        try require(!registry.finish("request", identity: UUID()) && registry.count == 1, "wrong identity cannot finish request")
        try require(!registry.finish("other-key", identity: original) && registry.count == 1, "identity cannot finish another key")
        try require(registry.cancel("request") && registry.count == 0, "cancel removes original request")
        try require(!registry.cancel("request"), "duplicate cancel reports no request")
        let replacement = try registered("request", in: &registry)
        try require(replacement != original, "same key gets new identity after cancel")
        try require(!registry.finish("request", identity: original), "old completion after cancel cannot finish replacement")
        try require(registry.count == 1 && registry.begin("request") == nil, "stale completion leaves replacement registered")
        try require(registry.finish("request", identity: replacement) && registry.count == 0, "replacement identity finishes replacement")
        try require(!registry.finish("request", identity: replacement), "completion is single-use")
        try require(!registry.cancel("missing") && !registry.cancel(""), "missing and empty key cancellation are harmless")

        var originals: [(String, UUID)] = []
        for index in 0..<8 {
            let key = "capacity-\(index)"
            originals.append((key, try registered(key, in: &registry)))
        }
        try require(registry.count == 8, "default capacity holds eight requests")
        try require(registry.begin("overflow") == nil && registry.count == 8, "default capacity rejects ninth request")
        try require(registry.begin("capacity-0") == nil, "duplicate key rejected at capacity")
        try require(registry.cancel("capacity-0") && registry.count == 7, "cancel releases capacity")
        let refill = try registered("capacity-0", in: &registry)
        try require(!registry.finish("capacity-0", identity: originals[0].1) && registry.count == 8, "stale completion at capacity cannot release replacement slot")
        registry.reset()
        try require(registry.count == 0, "reset clears all requests")
        for entry in originals {
            try require(!registry.finish(entry.0, identity: entry.1), "pre-reset identity cannot finish: \(entry.0)")
        }
        try require(!registry.finish("capacity-0", identity: refill), "reset invalidates replacement identity")
        let afterReset = try registered("capacity-0", in: &registry)
        try require(afterReset != refill, "same key after reset gets fresh identity")
        try require(!registry.finish("capacity-0", identity: refill) && registry.count == 1, "pre-reset callback cannot remove new request")
        try require(registry.finish("capacity-0", identity: afterReset), "post-reset identity completes")
        registry.reset()
        registry.reset()
        try require(registry.count == 0, "repeated empty reset is harmless")

        _ = try registered("limited-1", in: &registry, maximum: 2)
        _ = try registered("limited-2", in: &registry, maximum: 2)
        try require(registry.begin("limited-3", maximum: 2) == nil && registry.count == 2, "explicit capacity enforced")
        try require(registry.cancel("limited-1"), "cancel frees explicit-capacity slot")
        _ = try registered("limited-3", in: &registry, maximum: 2)
        try require(registry.count == 2, "explicit capacity reused after cancellation")
        registry.reset()
        try require(registry.count == 0, "final registry reset")
    }

    static func main() throws {
        try expiryChecks()
        try contextChecks()
        try discoveryChecks()
        try requestChecks()
        print("PASS: \(checks) lifecycle/discovery/request checks; synthetic data only; no network, Keychain or vehicle access.")
    }
}
