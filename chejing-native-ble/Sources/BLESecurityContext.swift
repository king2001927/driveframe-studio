import Foundation

// Routing isolation only, never a source of key authorization or vehicle ownership.
final class BLESecurityContext {
    enum Failure: Error { case invalidContext, expiredContext }
    struct Scope: Equatable {
        let accountFingerprint: String
        let vehicleFingerprint: String
        init(account: String, vehicle: String) throws {
            func valid(_ x: String) -> Bool {
                x.utf8.count == 64 && x.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            }
            guard valid(account), valid(vehicle) else { throw Failure.invalidContext }
            accountFingerprint = account; vehicleFingerprint = vehicle
        }
    }
    private let clock: () -> Date
    private let uptime: () -> TimeInterval
    private var deadline: TimeInterval?
    private(set) var expiresAt: Date?
    private(set) var scope: Scope?
    private(set) var generation: UInt64 = 0
    let authorizationProviderAvailable = false
    init(clock: @escaping () -> Date = Date.init,
         uptime: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.clock = clock; self.uptime = uptime
    }
    private func clear() {
        if scope != nil { generation &+= 1 }
        scope = nil; expiresAt = nil; deadline = nil
    }
    @discardableResult
    func update(account: String?, vehicle: String?, expiresAt requestedExpiry: Date? = nil) throws -> Bool {
        if account == nil && vehicle == nil {
            let changed = scope != nil; clear(); return changed
        }
        do {
            guard let account, let vehicle, let expiry = requestedExpiry else { throw Failure.invalidContext }
            let next = try Scope(account: account, vehicle: vehicle)
            let now = clock(), tick = uptime(), remaining = expiry.timeIntervalSince(now)
            guard now.timeIntervalSince1970.isFinite, expiry.timeIntervalSince1970.isFinite,
                  tick.isFinite, tick >= 0, remaining.isFinite, (tick + remaining).isFinite else { throw Failure.invalidContext }
            guard remaining > 0 else { throw Failure.expiredContext }
            let same = scope == next
            let sameExpiry = expiresAt == expiry
            let nextDeadline = tick + remaining
            if same && sameExpiry, let previous = deadline { deadline = min(previous, nextDeadline) }
            else { deadline = nextDeadline }
            if !same { generation &+= 1 }
            scope = next; expiresAt = expiry
            guard !(expireIfNeeded()) else { throw Failure.expiredContext }
            return !same
        } catch { clear(); throw error }
    }
    @discardableResult
    func expireIfNeeded() -> Bool {
        guard scope != nil else { return false }
        let now = clock().timeIntervalSince1970, tick = uptime()
        guard let expiry = expiresAt?.timeIntervalSince1970, let end = deadline,
              now.isFinite, tick.isFinite, tick >= 0, now < expiry, tick < end else {
            clear(); return true
        }
        return false
    }
    var state: String { scope == nil ? "accountRequired" : "authorizationRequired" }
    var summary: String {
        scope == nil ? "请先登录并读取本车 VIN，再配置数字钥匙" : "账号车辆上下文已隔离；仍需本机合法钥匙授权及服务端校时"
    }
    func publicStatus() -> [String:Any] {
        ["authorizationState":state,"authorizationProviderAvailable":authorizationProviderAvailable,
         "contextBound":scope != nil,"keyStored":false,"handshakeAccepted":false,
         "authenticated":false,"digitalKeyReady":false,"authorizationMessage":summary,
         "protocolReference":"MGControl 0.92.1 (137)","contextGeneration":generation]
    }
}
