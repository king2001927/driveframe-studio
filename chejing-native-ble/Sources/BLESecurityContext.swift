import Foundation

// Local UI routing scope only. A digest supplied by the local page is NOT
// server-verified vehicle ownership and can never install or unlock a key.
final class BLESecurityContext {
    enum Failure: Error { case invalidContext }
    struct Scope: Equatable {
        let accountFingerprint: String
        let vehicleFingerprint: String
        init(account: String, vehicle: String) throws {
            func valid(_ x: String) -> Bool {
                x.utf8.count == 64 && x.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            }
            guard valid(account), valid(vehicle) else { throw Failure.invalidContext }
            accountFingerprint=account; vehicleFingerprint=vehicle
        }
    }
    private(set) var scope: Scope?
    private(set) var generation: UInt64 = 0
    // The authorized provider is not implemented. Do not infer authorization
    // from a stored JSON value, discovery result, successful GATT or this scope.
    let authorizationProviderAvailable = false
    @discardableResult
    func update(account: String?, vehicle: String?) throws -> Bool {
        let next: Scope?
        if account == nil && vehicle == nil { next = nil }
        else {
            do {
                guard let account, let vehicle else { throw Failure.invalidContext }
                next = try Scope(account:account,vehicle:vehicle)
            } catch {
                if scope != nil { generation &+= 1 }
                scope = nil
                throw error
            }
        }
        guard scope != next else { return false }
        generation &+= 1; scope=next
        return true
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
