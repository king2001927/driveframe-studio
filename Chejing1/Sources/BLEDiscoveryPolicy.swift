import Foundation

// Discovery data is untrusted advertisement metadata, never key/vehicle identity.
enum BLEDiscoveryPolicy {
    enum ServiceShape { case empty, partial, complete }
    static func serviceShape(pairing: Int, writer: Int, receiver: Int) -> ServiceShape {
        if pairing == 0 && writer == 0 && receiver == 0 { return .empty }
        return pairing == 1 && writer == 1 && receiver == 1 ? .complete : .partial
    }
    static func signal(_ raw: Int) -> Int? { (-127...20).contains(raw) ? raw : nil }
    static func smoothed(_ raw: Int, previous: Int?) -> Int? {
        guard let signal = signal(raw) else { return previous }
        guard let previous else { return signal }
        return Int((Double(previous) * 0.7 + Double(signal) * 0.3).rounded())
    }
    static func age(lastSeen: TimeInterval, now: TimeInterval) -> TimeInterval {
        guard now.isFinite, lastSeen.isFinite else { return .infinity }
        return max(0, now - lastSeen)
    }
    static func canConnect(lastSeen: TimeInterval, now: TimeInterval) -> Bool {
        let elapsed = age(lastSeen: lastSeen, now: now)
        return now >= lastSeen && elapsed <= 25
    }
    static func orderedBefore(id: String, rssi: Int?, selected: String?,
                              otherID: String, otherRSSI: Int?) -> Bool {
        if (id == selected) != (otherID == selected) { return id == selected }
        if (rssi != nil) != (otherRSSI != nil) { return rssi != nil }
        if let rssi, let otherRSSI, rssi != otherRSSI { return rssi > otherRSSI }
        return id < otherID
    }
}
