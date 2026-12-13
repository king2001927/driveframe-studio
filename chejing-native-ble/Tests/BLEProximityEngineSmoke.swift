import Foundation

@main
struct BLEProximityEngineSmoke {
    private typealias Engine = BLEProximityEngine
    private static var checks = 0

    private static func check(_ condition: @autoclosure () -> Bool, _ label: String) {
        checks += 1
        if !condition() {
            fatalError("FAIL: \(label)")
        }
    }

    private static func configuration(
        nearDwell: TimeInterval = 5,
        awayDwell: TimeInterval = 6,
        maximumSampleGap: TimeInterval = 8,
        telemetryMaxAge: TimeInterval = 4,
        cooldown: TimeInterval = 12
    ) -> Engine.Configuration {
        Engine.Configuration(
            nearThreshold: -60,
            awayThreshold: -80,
            nearDwell: nearDwell,
            awayDwell: awayDwell,
            maximumSampleGap: maximumSampleGap,
            telemetryMaxAge: telemetryMaxAge,
            cooldown: cooldown,
            minimumSamples: 2
        )
    }

    private static func readiness(
        armed: Bool = true,
        authenticated: Bool = true,
        digitalKeyReady: Bool = true,
        signedTimeValid: Bool = true,
        postAuthInitialized: Bool = true,
        controlReceiptReady: Bool = true,
        connected: Bool = true
    ) -> Engine.Readiness {
        Engine.Readiness(
            armed: armed,
            authenticated: authenticated,
            digitalKeyReady: digitalKeyReady,
            signedTimeValid: signedTimeValid,
            postAuthInitialized: postAuthInitialized,
            controlReceiptReady: controlReceiptReady,
            connected: connected
        )
    }

    private static func facts(
        _ lockState: Engine.LockState = .locked,
        at sampledAt: TimeInterval,
        doorsClosed: Bool? = true,
        ignitionOff: Bool? = true,
        empty: Bool? = true,
        speedKPH: Double? = 0
    ) -> Engine.VehicleFacts {
        Engine.VehicleFacts(
            lockState: lockState,
            sampledAt: sampledAt,
            doorsConfirmedClosed: doorsClosed,
            ignitionConfirmedOff: ignitionOff,
            occupancyKnownEmpty: empty,
            speedKPH: speedKPH
        )
    }

    private static func testDwellHysteresisAndCooldown() {
        let engine = Engine(configuration: configuration())
        let ready = readiness()

        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "near first sample waits")
        check(engine.updateRSSI(-50, at: 3, readiness: ready, vehicle: facts(.locked, at: 3)) == .none,
              "two near samples do not skip dwell")
        check(engine.updateRSSI(-50, at: 5, readiness: ready, vehicle: facts(.locked, at: 5)) == .commandIntent(.unlock),
              "near dwell emits unlock intent")
        check(engine.zone == .near, "near zone committed")
        check(engine.complete(.unlock, receiptConfirmed: true, at: 5) == .none,
              "unlock receipt completes action")

        check(engine.updateRSSI(-70, at: 6, readiness: ready, vehicle: facts(.unlocked, at: 6)) == .none,
              "hysteresis band holds zone")
        check(engine.zone == .near, "hysteresis band preserves near")
        check(engine.updateRSSI(-90, at: 7, readiness: ready, vehicle: facts(.unlocked, at: 7)) == .none,
              "away candidate starts")
        check(engine.updateRSSI(-70, at: 8, readiness: ready, vehicle: facts(.unlocked, at: 8)) == .none,
              "hysteresis band clears candidate")
        check(engine.updateRSSI(-90, at: 9, readiness: ready, vehicle: facts(.unlocked, at: 9)) == .none,
              "away dwell restarts after band")
        check(engine.updateRSSI(-90, at: 15, readiness: ready, vehicle: facts(.unlocked, at: 15)) == .blocked(.cooldown),
              "away transition observes cooldown")
        check(engine.zone == .away, "away zone committed despite cooldown")
        check(engine.reevaluate(at: 17, readiness: ready, vehicle: facts(.unlocked, at: 17)) == .commandIntent(.lock),
              "lock intent emits after cooldown")
        check(engine.reevaluate(at: 18, readiness: ready, vehicle: facts(.unlocked, at: 18)) == .blocked(.commandInFlight),
              "in-flight action cannot emit twice")
        check(engine.complete(.lock, receiptConfirmed: true, at: 18) == .none,
              "lock receipt completes action")
    }

    private static func testMaximumSampleGapResetsDwell() {
        let engine = Engine(configuration: configuration(nearDwell: 5, maximumSampleGap: 3, cooldown: 0))
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "gap test starts candidate")
        check(engine.updateRSSI(-50, at: 4, readiness: ready, vehicle: facts(.locked, at: 4)) == .none,
              "sample beyond maximum gap restarts candidate")
        check(engine.updateRSSI(-50, at: 7, readiness: ready, vehicle: facts(.locked, at: 7)) == .none,
              "restarted candidate still owes dwell")
        check(engine.updateRSSI(-50, at: 9, readiness: ready, vehicle: facts(.locked, at: 9)) == .commandIntent(.unlock),
              "dwell completes from post-gap sample")
        check(engine.zone == .near, "near commits after restarted dwell")
    }

    private static func testStartupAwayDoesNotLock() {
        let engine = Engine(configuration: configuration(nearDwell: 1, awayDwell: 1, cooldown: 0))
        let ready = readiness()
        check(engine.updateRSSI(-90, at: 0, readiness: ready, vehicle: facts(.unlocked, at: 0)) == .none,
              "startup-away first sample waits")
        check(engine.updateRSSI(-90, at: 1, readiness: ready, vehicle: facts(.unlocked, at: 1)) == .zoneChanged(.away),
              "startup-away commits zone without lock")
        check(engine.updateRSSI(-90, at: 2, readiness: ready, vehicle: facts(.unlocked, at: 2)) == .none,
              "continued startup-away has no action")
        check(engine.zone == .away, "startup-away remains away")
    }

    private static func testNilRSSIStaleAwayDwell() {
        let engine = Engine(configuration: configuration(
            nearDwell: 1, awayDwell: 1, maximumSampleGap: 5, cooldown: 0
        ))
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "known near first sample waits")
        check(engine.updateRSSI(-50, at: 1, readiness: ready, vehicle: facts(.locked, at: 1)) == .commandIntent(.unlock),
              "known near dwell emits one unlock intent")
        check(engine.complete(.unlock, receiptConfirmed: true, at: 1) == .none,
              "positive receipt completes unlock")
        check(engine.updateRSSI(nil, at: 2, readiness: ready, vehicle: facts(.unlocked, at: 2)) == .blocked(.signalUnavailable),
              "nil RSSI means unknown distance")
        check(engine.updateRSSI(127, at: 3, readiness: ready, vehicle: facts(.unlocked, at: 3)) == .blocked(.signalUnavailable),
              "CoreBluetooth RSSI sentinel means unknown distance")
        check(engine.updateRSSI(-90, at: 4, readiness: ready, vehicle: facts(.unlocked, at: 4)) == .none,
              "first explicit far sample only begins candidate")
        check(engine.updateRSSI(-90, at: 5, readiness: ready, vehicle: facts(.unlocked, at: 5)) == .zoneChanged(.away),
              "unknown-to-away startup never creates lock intent")
        check(engine.zone == .away, "far zone follows actual valid samples only")
    }

    private static func testReadinessGatesIndividually() {
        let cases: [(String, Engine.Readiness, Engine.Block)] = [
            ("authentication", readiness(authenticated: false), .unauthenticated),
            ("digital key", readiness(digitalKeyReady: false), .keyNotReady),
            ("signed time", readiness(signedTimeValid: false), .signedTimeRequired),
            ("post-auth", readiness(postAuthInitialized: false), .postAuthRequired),
            ("receipt channel", readiness(controlReceiptReady: false), .receiptChannelRequired),
            ("connection", readiness(connected: false), .connectionRequired)
        ]
        let ready = readiness()
        for (name, missing, expectedBlock) in cases {
            let engine = Engine(configuration: configuration())
            check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
                  "\(name): initial sample")
            check(engine.updateRSSI(-50, at: 5, readiness: missing, vehicle: facts(.locked, at: 5)) == .blocked(expectedBlock),
                  "\(name): missing readiness blocks intent")
            check(engine.reevaluate(at: 6, readiness: ready, vehicle: facts(.locked, at: 6)) == .commandIntent(.unlock),
                  "\(name): restored readiness permits intent")
        }
    }

    private static func unlockOutcome(_ vehicle: Engine.VehicleFacts, name: String) -> Engine.Event {
        let engine = Engine(configuration: configuration())
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "\(name): first near sample")
        return engine.updateRSSI(-50, at: 5, readiness: ready, vehicle: vehicle)
    }

    private static func testUnlockVehicleFactsAndFreshness() {
        check(unlockOutcome(facts(.locked, at: 1, speedKPH: 0), name: "fresh stopped") == .commandIntent(.unlock),
              "unlock accepts locked stopped ignition-off facts at max age")
        check(unlockOutcome(facts(.locked, at: 1, speedKPH: 0.5), name: "speed boundary") == .commandIntent(.unlock),
              "unlock accepts the inclusive stopped-speed boundary")
        check(unlockOutcome(facts(.locked, at: 0), name: "stale") == .blocked(.staleVehicleState),
              "unlock rejects stale vehicle telemetry")
        check(unlockOutcome(facts(.unknown, at: 5), name: "unknown lock state") == .blocked(.invalidTelemetry),
              "unlock rejects unknown lock state")
        check(unlockOutcome(facts(.locked, at: 5, speedKPH: 1), name: "moving") == .blocked(.vehicleMoving),
              "unlock rejects moving vehicle")
        check(unlockOutcome(facts(.locked, at: 5, ignitionOff: nil), name: "unknown ignition") == .blocked(.ignitionNotConfirmedOff),
              "unlock rejects unknown ignition")
        check(unlockOutcome(facts(.locked, at: 5, ignitionOff: false), name: "ignition on") == .blocked(.ignitionNotConfirmedOff),
              "unlock rejects ignition not confirmed off")
        check(unlockOutcome(facts(.unlocked, at: 5), name: "already unlocked") == .blocked(.vehicleNotLocked),
              "unlock rejects unlocked vehicle")
        check(unlockOutcome(facts(.locked, at: 5, speedKPH: nil), name: "unknown speed") == .blocked(.invalidTelemetry),
              "unlock rejects unknown speed")
    }

    private static func lockOutcome(_ vehicle: Engine.VehicleFacts, name: String) -> Engine.Event {
        let engine = Engine(configuration: configuration(
            nearDwell: 1, awayDwell: 1, maximumSampleGap: 4, cooldown: 0
        ))
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "\(name): near candidate starts")
        check(engine.updateRSSI(-50, at: 1, readiness: ready, vehicle: facts(.locked, at: 1)) == .commandIntent(.unlock),
              "\(name): near transition emits unlock")
        check(engine.complete(.unlock, receiptConfirmed: true, at: 1) == .none,
              "\(name): unlock receipt completes")
        check(engine.updateRSSI(-90, at: 2, readiness: ready, vehicle: facts(.unlocked, at: 2)) == .none,
              "\(name): away candidate starts")
        return engine.updateRSSI(-90, at: 3, readiness: ready, vehicle: vehicle)
    }

    private static func testLockVehicleFacts() {
        check(lockOutcome(facts(.unlocked, at: 3), name: "valid unlocked") == .commandIntent(.lock),
              "lock accepts unlocked stopped safe facts")
        check(lockOutcome(facts(.unlocked, at: 3, doorsClosed: false), name: "doors open") == .blocked(.doorsNotConfirmedClosed),
              "lock rejects open doors")
        check(lockOutcome(facts(.unlocked, at: 3, doorsClosed: nil), name: "doors unknown") == .blocked(.doorsNotConfirmedClosed),
              "lock rejects unknown door state")
        check(lockOutcome(facts(.unlocked, at: 3, empty: false), name: "occupied") == .blocked(.occupancyNotConfirmedEmpty),
              "lock rejects occupied vehicle")
        check(lockOutcome(facts(.unlocked, at: 3, empty: nil), name: "occupancy unknown") == .blocked(.occupancyNotConfirmedEmpty),
              "lock rejects unknown occupancy")
        check(lockOutcome(facts(.unlocked, at: 3, ignitionOff: false), name: "ignition on") == .blocked(.ignitionNotConfirmedOff),
              "lock rejects ignition not confirmed off")
        check(lockOutcome(facts(.unlocked, at: 3, ignitionOff: nil), name: "ignition unknown") == .blocked(.ignitionNotConfirmedOff),
              "lock rejects unknown ignition")
        check(lockOutcome(facts(.unlocked, at: 3, speedKPH: 1), name: "moving") == .blocked(.vehicleMoving),
              "lock rejects moving vehicle")
        check(lockOutcome(facts(.locked, at: 3), name: "already locked") == .blocked(.vehicleNotUnlocked),
              "lock rejects already-locked state")
        check(lockOutcome(facts(.unknown, at: 3), name: "unknown lock state") == .blocked(.invalidTelemetry),
              "lock rejects unknown lock state")
        check(lockOutcome(facts(.unlocked, at: -2), name: "stale telemetry") == .blocked(.staleVehicleState),
              "lock rejects stale vehicle telemetry")
        check(lockOutcome(facts(.unlocked, at: 3, speedKPH: nil), name: "unknown speed") == .blocked(.invalidTelemetry),
              "lock rejects unknown speed")
    }

    private static func testReceiptFailureResetsZoneAndIntentIsOneShot() {
        let engine = Engine(configuration: configuration(nearDwell: 1, cooldown: 3))
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "receipt test starts candidate")
        check(engine.updateRSSI(-50, at: 1, readiness: ready, vehicle: facts(.locked, at: 1)) == .commandIntent(.unlock),
              "receipt test emits one intent")
        check(engine.reevaluate(at: 1, readiness: ready, vehicle: facts(.locked, at: 1)) == .blocked(.commandInFlight),
              "in-flight intent is not repeated")
        check(engine.complete(.unlock, receiptConfirmed: false, at: 1) == .blocked(.receiptRejected),
              "negative receipt completes with reset")
        check(engine.zone == .unknown, "negative receipt resets zone")
        check(engine.reevaluate(at: 2, readiness: ready, vehicle: facts(.locked, at: 2)) == .none,
              "negative receipt clears pending intent")
    }

    private static func testClockRollback() {
        let engine = Engine(configuration: configuration())
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 10, readiness: ready, vehicle: facts(.locked, at: 10)) == .none,
              "clock test starts candidate")
        check(engine.updateRSSI(-50, at: 9, readiness: ready, vehicle: facts(.locked, at: 9)) == .blocked(.invalidClock),
              "RSSI timestamp rollback is rejected")
        check(engine.zone == .unknown, "RSSI timestamp rollback resets zone")
        check(engine.updateRSSI(-50, at: 9, readiness: ready, vehicle: facts(.locked, at: 9)) == .none,
              "fresh timeline can restart after reset")
        check(engine.reevaluate(at: 8, readiness: ready, vehicle: facts(.locked, at: 8)) == .blocked(.invalidClock),
              "reevaluation timestamp rollback is rejected")
        check(engine.reevaluate(at: 9, readiness: ready, vehicle: facts(.locked, at: 9)) == .none,
              "reevaluation after rollback starts clean")
        check(engine.complete(.unlock, receiptConfirmed: true, at: 8) == .blocked(.invalidClock),
              "completion timestamp rollback is rejected")
        check(engine.complete(.unlock, receiptConfirmed: true, at: 10) == .blocked(.noPendingAction),
              "completion after reset has no pending action")
    }

    private static func testDisarmResetsState() {
        let engine = Engine(configuration: configuration(nearDwell: 1, cooldown: 0))
        let ready = readiness()
        check(engine.updateRSSI(-50, at: 0, readiness: ready, vehicle: facts(.locked, at: 0)) == .none,
              "disarm test starts candidate")
        check(engine.updateRSSI(-50, at: 1, readiness: ready, vehicle: facts(.locked, at: 1)) == .commandIntent(.unlock),
              "disarm test creates pending action")
        check(engine.updateRSSI(-50, at: 2, readiness: readiness(armed: false), vehicle: facts(.locked, at: 2)) == .blocked(.notArmed),
              "disarmed update blocks and resets")
        check(engine.zone == .unknown, "disarm resets zone")
        check(engine.reevaluate(at: 2, readiness: ready, vehicle: facts(.locked, at: 2)) == .none,
              "disarm clears pending action")
    }

    static func main() {
        testDwellHysteresisAndCooldown()
        testMaximumSampleGapResetsDwell()
        testStartupAwayDoesNotLock()
        testNilRSSIStaleAwayDwell()
        testReadinessGatesIndividually()
        testUnlockVehicleFactsAndFreshness()
        testLockVehicleFacts()
        testReceiptFailureResetsZoneAndIntentIsOneShot()
        testClockRollback()
        testDisarmResetsState()
        print("dynamic checks: \(checks)")
        print("PASS")
    }
}
