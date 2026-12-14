import Foundation

@main
struct BLEAuthorizationSmoke {
    static var checks = 0
    static func require(_ condition: @autoclosure () throws -> Bool, _ label: String) throws {
        checks += 1
        if try !condition() { throw NSError(domain: "OfflineAuthorizationTest", code: checks, userInfo: [NSLocalizedDescriptionKey:label]) }
    }
    static func expectError(_ label: String, _ op: () throws -> Void) throws {
        var failed = false
        do { try op() } catch { failed = true }
        try require(failed, label)
    }
    static func main() throws {
        let installation = String(repeating: "a", count: 32)
        let scope = try BLEKeyScope(accountID:"synthetic-account", vin:"LSJ00000000000001", installationID:installation)
        let now = Date(timeIntervalSince1970:1_700_000_000)
        func record(key: Int = 16, credential: Int = 137, counter: Int = 4,
                    from: TimeInterval = -10, until: TimeInterval = 10) -> BLEAuthorizedCredential {
            BLEAuthorizedCredential(scope:scope,key:Data(repeating:1,count:key),credential:Data(repeating:2,count:credential),counter:Data(repeating:3,count:counter),validFrom:now.addingTimeInterval(from),validUntil:now.addingTimeInterval(until))
        }
        _ = try record().checked(for:scope,now:now)
        try require(!scope.storageName.contains("synthetic-account") && !scope.storageName.contains("LSJ00000000000001"),"hashed storage scope")
        try require(record().description == "BLEAuthorizedCredential(<redacted>)","description redacted")
        try require(BLEKeyScope.validInstallationID(installation),"installation length")
        try require(!BLEKeyScope.validInstallationID(UUID().uuidString),"hyphenated installation rejected")
        for n in [0,15,17] { try expectError("key size") { _ = try record(key:n).checked(for:scope,now:now) } }
        for n in [0,16,136,138,255] { try expectError("credential size") { _ = try record(credential:n).checked(for:scope,now:now) } }
        for n in [0,3,5] { try expectError("counter size") { _ = try record(counter:n).checked(for:scope,now:now) } }
        let other = try BLEKeyScope(accountID:"another-account",vin:"LSJ00000000000001",installationID:installation)
        try expectError("account mismatch") { _ = try record().checked(for:other,now:now) }
        let otherDevice = try BLEKeyScope(accountID:"synthetic-account",vin:"LSJ00000000000001",installationID:String(repeating:"b",count:32))
        try expectError("device mismatch") { _ = try record().checked(for:otherDevice,now:now) }
        try expectError("future material") { _ = try record(from:1).checked(for:scope,now:now) }
        try expectError("expiry exclusive") { _ = try record(until:0).checked(for:scope,now:now) }
        try expectError("empty validity interval") { _ = try record(from:1,until:1).checked(for:scope,now:now) }
        try expectError("non-finite time") { _ = try record().checked(for:scope,now:Date(timeIntervalSince1970:.nan)) }
        _ = try record(from:0).checked(for:scope,now:now)
        let expiry = now.addingTimeInterval(60)
        let c = BLESecurityContext(clock: { now }, uptime: { 1_000 })
        let account = String(repeating:"1",count:64),vehicle = String(repeating:"2",count:64)
        try require(try c.update(account:account,vehicle:vehicle,expiresAt:expiry),"first scope changes")
        try require(!(try c.update(account:account,vehicle:vehicle,expiresAt:expiry)),"identical scope is idempotent")
        try require(try c.update(account:account,vehicle:String(repeating:"3",count:64),expiresAt:expiry),"vehicle change invalidates")
        try require(c.generation == 2,"generation progresses")
        try require(!c.authorizationProviderAvailable,"context cannot establish ownership")
        try expectError("malformed context rejected") { _ = try c.update(account:"not-a-digest",vehicle:vehicle,expiresAt:expiry) }
        try require(c.scope == nil,"invalid context clears prior identity")
        try require(c.state == "accountRequired","invalid identity fails closed")
        _ = try c.update(account:account,vehicle:vehicle,expiresAt:expiry)
        try require(try c.update(account:nil,vehicle:nil),"logout clears")
        let status = c.publicStatus()
        try require(status["digitalKeyReady"] as? Bool == false && status["authenticated"] as? Bool == false,"status cannot promote a key")
        print("PASS: \(checks) credential/context checks; no network, keychain writes or real keys.")
    }
}
