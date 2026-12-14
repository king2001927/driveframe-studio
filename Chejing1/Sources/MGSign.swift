import Foundation
import CryptoKit

// Same request signing as 0.6.2 `mgsign.js` / `auth.js`. No third-party code is loaded.
enum MGSign {
    static let appType = "mgapp"
    static let base = URL(string: "https://mp.ebanma.com")!
    static let captchaId = "b4800c43901c4113856a95938560ae0a"
    private static let key = "7348a8950be64ed280e88ce9"
    static let paths = (
        send: "/app-mp/uais/1.1/graphicVerificationV2",
        login: "/app-mp/uais/1.0/quickLoginByVcodeV2",
        exchange: "/app-mp/user/1.1/getOutSideServiceToken",
        vehicles: "/app-mp/user/1.0/findSimpleBoundVehicleList"
    )
    static func timestamp(_ date: Date) -> String { String(Int64((date.timeIntervalSince1970 * 1000).rounded())) }

    // UTF-16 code-unit order matches JavaScript Array.prototype.sort().
    static func sortedPayload(_ values: [String]) -> String {
        values.sorted { a, b in
            let x = Array(a.utf16), y = Array(b.utf16)
            for i in 0..<min(x.count, y.count) where x[i] != y[i] { return x[i] < y[i] }
            return x.count < y.count
        }.joined()
    }
    static func signature(appType: String = MGSign.appType, timestamp: String, signedPath: String, dataJSON: String, key: String = MGSign.key) -> String {
        let payload = sortedPayload([appType, timestamp, signedPath, dataJSON, key])
        let mac = HMAC<SHA256>.authenticationCode(for: Data(payload.utf8), using: SymmetricKey(data: Data(key.utf8)))
        let raw = Data(mac)
        return raw.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    // Equivalent to URLSearchParams used by 0.6.2: space is '+', '*' remains literal.
    static func formURLEncoded(_ fields: [(String, String)]) -> Data {
        let safe = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.*".utf8)
        let body = fields.map { key, value in
            key + "=" + value.utf8.map { byte -> String in
                if safe.contains(byte) { return String(UnicodeScalar(byte)) }
                if byte == 32 { return "+" }
                return String(format: "%%%02X", byte)
            }.joined()
        }.joined(separator: "&")
        return Data(body.utf8)
    }
    static func digits(_ value: String) -> String { value.filter { $0.isASCII && $0.isNumber } }
    static func phone(_ value: String) -> String? {
        var n = digits(value)
        if n.count == 13 && n.hasPrefix("86") { n = String(n.dropFirst(2)) }
        guard n.count == 11, n.hasPrefix("1"), let second = n.utf8.dropFirst().first, (51...57).contains(second) else { return nil }
        return n
    }
    static func code(_ value: String) -> String? {
        let n = digits(value)
        return (4...8).contains(n.count) ? n : nil
    }
    static func mask(_ phone: String) -> String {
        phone.count > 7 ? "\(phone.prefix(3))****\(phone.suffix(4))" : "***\(phone.suffix(2))"
    }
}
