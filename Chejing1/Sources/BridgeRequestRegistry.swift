import Foundation

// A completion can only retire the exact request generation that registered it.
// Accessed on the main queue by the host; pure Swift tests need no networking.
struct BridgeRequestRegistry {
    private var active: [String: UUID] = [:]
    var count: Int { active.count }
    mutating func begin(_ key: String, maximum: Int = 8) -> UUID? {
        guard !key.isEmpty, key.utf8.count <= 128, active[key] == nil, active.count < maximum else { return nil }
        let identity = UUID(); active[key] = identity; return identity
    }
    mutating func finish(_ key: String, identity: UUID) -> Bool {
        guard active[key] == identity else { return false }
        active.removeValue(forKey: key); return true
    }
    @discardableResult mutating func cancel(_ key: String) -> Bool { active.removeValue(forKey: key) != nil }
    mutating func reset() { active.removeAll() }
}
