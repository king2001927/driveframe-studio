import Foundation
import CryptoKit
import Security

// Native-only contract. Creation is reserved for a verified, owner-authorized
// provisioning provider. The web bridge exposes neither import nor key values.
struct BLEKeyScope: Codable, Equatable {
    let accountHash: String
    let vehicleHash: String
    let installationID: String
    init(accountID: String, vin: String, installationID: String) throws {
        guard !accountID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              vin.count == 17, vin.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) }),
              Self.validInstallationID(installationID) else { throw BLEAuthorizationFailure.invalidScope }
        self.accountHash = Self.hash(accountID)
        self.vehicleHash = Self.hash(vin)
        self.installationID = installationID
    }
    static func validInstallationID(_ x: String) -> Bool {
        x.utf8.count == 32 && x.utf8.allSatisfy { (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }
    }
    private static func hash(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).map { String(format:"%02x",$0) }.joined() }
    var storageName: String { "authorized-key.v1.\(accountHash).\(vehicleHash)" }
}

enum BLEAuthorizationFailure: Error {
    case invalidScope, wrongScope, invalidMaterial, notYetValid, expired
    case storageUnavailable, corruptRecord, roundTripMismatch
}

struct BLEAuthorizedCredential: Codable, CustomStringConvertible, CustomDebugStringConvertible {
    var description: String { "BLEAuthorizedCredential(<redacted>)" }
    var debugDescription: String { description }
    let scope: BLEKeyScope
    let key: Data
    let credential: Data
    let counter: Data
    let validFrom: Date
    let validUntil: Date
    // This validates structure/identity/time only, NOT the authenticity of a server response.
    // Callers must validate provider ownership and binding before constructing a record.
    func checked(for expected: BLEKeyScope, now: Date) throws -> BLEAuthorizedCredential {
        guard scope == expected else { throw BLEAuthorizationFailure.wrongScope }
        guard key.count == 16, credential.count == 137, counter.count == 4,
              validFrom.timeIntervalSince1970.isFinite, validUntil.timeIntervalSince1970.isFinite,
              now.timeIntervalSince1970.isFinite, validFrom < validUntil else { throw BLEAuthorizationFailure.invalidMaterial }
        guard now >= validFrom else { throw BLEAuthorizationFailure.notYetValid }
        guard now < validUntil else { throw BLEAuthorizationFailure.expired }
        return self
    }
}

final class BLECredentialVault {
    private let service: String
    init(service: String = (Bundle.main.bundleIdentifier ?? "app.mgfusion.bletest") + ".ble.owned.v1") { self.service = service }
    private func query(_ name: String) -> [String:Any] {
        [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service, kSecAttrAccount as String:name]
    }
    private func read(_ name: String) throws -> Data? {
        var q=query(name); q[kSecReturnData as String]=true; q[kSecMatchLimit as String]=kSecMatchLimitOne
        var item: CFTypeRef?; let status=SecItemCopyMatching(q as CFDictionary,&item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data=item as? Data else { throw BLEAuthorizationFailure.storageUnavailable }
        return data
    }
    private func write(_ name: String, data: Data) throws {
        let values: [String:Any] = [kSecValueData as String:data,kSecAttrAccessible as String:kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status=SecItemUpdate(query(name) as CFDictionary,values as CFDictionary)
        if status == errSecItemNotFound {
            var q=query(name); for(k,v) in values { q[k]=v }
            guard SecItemAdd(q as CFDictionary,nil) == errSecSuccess else { throw BLEAuthorizationFailure.storageUnavailable }
        } else if status != errSecSuccess { throw BLEAuthorizationFailure.storageUnavailable }
    }
    func installationID() throws -> String {
        if let data=try read("installation.v1") {
            guard let value=String(data:data,encoding:.utf8), BLEKeyScope.validInstallationID(value) else { throw BLEAuthorizationFailure.corruptRecord }
            return value
        }
        let value=UUID().uuidString.replacingOccurrences(of:"-",with:"").lowercased(); try write("installation.v1",data:Data(value.utf8))
        guard try read("installation.v1") == Data(value.utf8) else { throw BLEAuthorizationFailure.roundTripMismatch }
        return value
    }
    func load(scope: BLEKeyScope, now: Date) throws -> BLEAuthorizedCredential? {
        guard let data=try read(scope.storageName) else { return nil }
        guard let record=try? JSONDecoder().decode(BLEAuthorizedCredential.self,from:data) else { throw BLEAuthorizationFailure.corruptRecord }
        return try record.checked(for:scope,now:now)
    }
    // No web route invokes this. A future verified provisioning provider may save
    // only after server binding/validity checks; writing is followed by read-back.
    func saveVerified(_ record: BLEAuthorizedCredential, scope: BLEKeyScope, now: Date) throws {
        _ = try record.checked(for:scope,now:now)
        let bytes=try JSONEncoder().encode(record); try write(scope.storageName,data:bytes)
        guard try read(scope.storageName) == bytes else { throw BLEAuthorizationFailure.roundTripMismatch }
        _ = try load(scope:scope,now:now)
    }
    func removeLocal(scope: BLEKeyScope) throws {
        let status=SecItemDelete(query(scope.storageName) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BLEAuthorizationFailure.storageUnavailable }
    }
}
