import Foundation

/// Pure policy only: produces one-shot intents; never sends GATT commands.
/// A native command executor must independently verify authenticated session,
/// post-auth readiness, live vehicle state and the returned receipt.
final class BLEProximityEngine {
    enum Zone: String, Equatable { case unknown, near, away }
    enum Action: Equatable { case unlock, lock }
    enum LockState: Equatable { case locked, unlocked, unknown }
    enum Block: String, Equatable {
        case notArmed, unauthenticated, keyNotReady, signedTimeRequired
        case postAuthRequired, receiptChannelRequired, connectionRequired
        case staleVehicleState, vehicleNotLocked, vehicleNotUnlocked
        case doorsNotConfirmedClosed, ignitionNotConfirmedOff
        case occupancyNotConfirmedEmpty, vehicleMoving, invalidTelemetry
        case cooldown, commandInFlight, noPendingAction, actionMismatch
        case invalidRSSI, invalidClock, receiptRejected, signalUnavailable
    }
    enum Event: Equatable {
        case none
        case zoneChanged(Zone)
        case commandIntent(Action)
        case blocked(Block)
    }

    struct Configuration {
        let nearThreshold: Int
        let awayThreshold: Int
        let nearDwell: TimeInterval
        let awayDwell: TimeInterval
        let maximumSampleGap: TimeInterval
        let telemetryMaxAge: TimeInterval
        let cooldown: TimeInterval
        let minimumSamples: Int

        init(nearThreshold: Int = -62, awayThreshold: Int = -82,
             nearDwell: TimeInterval = 5, awayDwell: TimeInterval = 25,
             maximumSampleGap: TimeInterval = 8,
             telemetryMaxAge: TimeInterval = 10, cooldown: TimeInterval = 90,
             minimumSamples: Int = 2) {
            precondition(nearThreshold > awayThreshold)
            precondition(nearDwell > 0 && awayDwell > 0)
            precondition(maximumSampleGap > 0 && telemetryMaxAge > 0 && cooldown >= 0)
            precondition(minimumSamples >= 2)
            self.nearThreshold = nearThreshold; self.awayThreshold = awayThreshold
            self.nearDwell = nearDwell; self.awayDwell = awayDwell
            self.maximumSampleGap = maximumSampleGap
            self.telemetryMaxAge = telemetryMaxAge; self.cooldown = cooldown
            self.minimumSamples = minimumSamples
        }
    }

    struct Readiness {
        let armed: Bool
        let authenticated: Bool
        let digitalKeyReady: Bool
        let signedTimeValid: Bool
        let postAuthInitialized: Bool
        let controlReceiptReady: Bool
        let connected: Bool

        var backgroundEligible: Bool {
            armed && authenticated && digitalKeyReady && signedTimeValid &&
            postAuthInitialized && controlReceiptReady && connected
        }
        fileprivate var block: Block? {
            if !armed { return .notArmed }
            if !authenticated { return .unauthenticated }
            if !digitalKeyReady { return .keyNotReady }
            if !signedTimeValid { return .signedTimeRequired }
            if !postAuthInitialized { return .postAuthRequired }
            if !controlReceiptReady { return .receiptChannelRequired }
            if !connected { return .connectionRequired }
            return nil
        }
    }

    struct VehicleFacts {
        let lockState: LockState
        let sampledAt: TimeInterval
        let doorsConfirmedClosed: Bool?
        let ignitionConfirmedOff: Bool?
        let occupancyKnownEmpty: Bool?
        let speedKPH: Double?

        fileprivate func block(for action: Action, now: TimeInterval,
                               maximumAge: TimeInterval) -> Block? {
            guard sampledAt.isFinite, sampledAt >= 0, now.isFinite, sampledAt <= now,
                  now - sampledAt <= maximumAge else { return .staleVehicleState }
            guard lockState != .unknown else { return .invalidTelemetry }
            switch action {
            case .unlock:
                guard lockState == .locked else { return .vehicleNotLocked }
                guard ignitionConfirmedOff == true else { return .ignitionNotConfirmedOff }
                guard let speedKPH, speedKPH.isFinite, speedKPH >= 0 else { return .invalidTelemetry }
                guard speedKPH <= 0.5 else { return .vehicleMoving }
            case .lock:
                guard lockState == .unlocked else { return .vehicleNotUnlocked }
                guard doorsConfirmedClosed == true else { return .doorsNotConfirmedClosed }
                guard ignitionConfirmedOff == true else { return .ignitionNotConfirmedOff }
                guard occupancyKnownEmpty == true else { return .occupancyNotConfirmedEmpty }
                guard let speedKPH, speedKPH.isFinite, speedKPH >= 0 else { return .invalidTelemetry }
                guard speedKPH <= 0.5 else { return .vehicleMoving }
            }
            return nil
        }
    }

    private struct Candidate {
        let zone: Zone
        let beganAt: TimeInterval
        var lastAt: TimeInterval
        var samples: Int
    }

    let configuration: Configuration
    private(set) var zone: Zone = .unknown
    private(set) var lastBlock: Block?
    private var candidate: Candidate?
    private var lastTimestamp: TimeInterval?
    private var desiredAction: Action?
    private var inFlight: Action?
    private var cooldownUntil: TimeInterval = 0

    init(configuration: Configuration = Configuration()) { self.configuration = configuration }

    func reset() {
        zone = .unknown; candidate = nil; lastTimestamp = nil
        desiredAction = nil; inFlight = nil; cooldownUntil = 0; lastBlock = nil
    }

    func updateRSSI(_ rssi: Int?, at now: TimeInterval,
                    readiness: Readiness, vehicle: VehicleFacts) -> Event {
        guard validTime(now) else { reset(); return block(.invalidClock) }
        guard readiness.armed else { reset(); return block(.notArmed) }
        if let prior = lastTimestamp, now < prior { reset(); return block(.invalidClock) }
        lastTimestamp = now

        if rssi == 127 { return updateRSSI(nil, at: now, readiness: readiness, vehicle: vehicle) }
        guard let rssi else {
            candidate = nil; zone = .unknown
            if inFlight == nil { desiredAction = nil }
            return block(.signalUnavailable)
        }
        guard (-127...20).contains(rssi) else {
            candidate = nil; zone = .unknown
            if inFlight == nil { desiredAction = nil }
            return block(.invalidRSSI)
        }
        let target: Zone? = rssi >= configuration.nearThreshold ? .near :
            (rssi <= configuration.awayThreshold ? .away : nil)
        guard let target else { candidate = nil; return .none }

        if target == .near && zone == .near { candidate = nil; return emitIfReady(at: now, readiness: readiness, vehicle: vehicle) }
        if target == .away && zone == .away { candidate = nil; return .none }
        if let current = candidate, current.zone == target,
           now >= current.lastAt, now - current.lastAt <= configuration.maximumSampleGap {
            var next = current; next.lastAt = now; next.samples += 1; candidate = next
        } else {
            candidate = Candidate(zone: target, beganAt: now, lastAt: now, samples: 1)
        }
        guard let current = candidate,
              current.samples >= configuration.minimumSamples,
              now - current.beganAt >= (target == .near ? configuration.nearDwell : configuration.awayDwell) else {
            return .none
        }

        let previous = zone
        zone = target; candidate = nil
        if target == .near {
            desiredAction = .unlock
            return emitIfReady(at: now, readiness: readiness, vehicle: vehicle)
        }
        // Never lock merely because the process started far from the car.
        guard previous == .near else { desiredAction = nil; return .zoneChanged(.away) }
        desiredAction = .lock
        return emitIfReady(at: now, readiness: readiness, vehicle: vehicle)
    }

    /// Call again when signed auth, a fresh vehicle snapshot or the link changes.
    func reevaluate(at now: TimeInterval, readiness: Readiness, vehicle: VehicleFacts) -> Event {
        guard validTime(now), lastTimestamp.map({ now >= $0 }) ?? true else { reset(); return block(.invalidClock) }
        lastTimestamp = now
        guard readiness.armed else { reset(); return block(.notArmed) }
        guard desiredAction != nil else { return .none }
        return emitIfReady(at: now, readiness: readiness, vehicle: vehicle)
    }

    @discardableResult
    func complete(_ action: Action, receiptConfirmed: Bool, at now: TimeInterval) -> Event {
        guard validTime(now), lastTimestamp.map({ now >= $0 }) ?? true else { reset(); return block(.invalidClock) }
        lastTimestamp = now
        guard let pending = inFlight else { return block(.noPendingAction) }
        guard pending == action else { return block(.actionMismatch) }
        inFlight = nil; desiredAction = nil
        cooldownUntil = now + configuration.cooldown
        if !receiptConfirmed { zone = .unknown; candidate = nil }
        lastBlock = receiptConfirmed ? nil : .receiptRejected
        return receiptConfirmed ? .none : .blocked(.receiptRejected)
    }

    private func emitIfReady(at now: TimeInterval, readiness: Readiness,
                             vehicle: VehicleFacts) -> Event {
        guard let action = desiredAction else { return .none }
        if let block = readiness.block { return self.block(block) }
        if inFlight != nil { return self.block(.commandInFlight) }
        guard now >= cooldownUntil else { return self.block(.cooldown) }
        if let block = vehicle.block(for: action, now: now, maximumAge: configuration.telemetryMaxAge) {
            return self.block(block)
        }
        inFlight = action; lastBlock = nil
        return .commandIntent(action)
    }

    private func validTime(_ value: TimeInterval) -> Bool { value.isFinite && value >= 0 }
    private func block(_ reason: Block) -> Event { lastBlock = reason; return .blocked(reason) }
}
