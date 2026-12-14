import Foundation
import CryptoKit

enum MGError: Error, LocalizedError, Equatable {
    case invalidInput(String), network, timeout, cancelled, invalidResponse, tooLarge, missingToken, captchaFailed, storage
    case http(Int), service(code: String, message: String)
    var errorDescription: String? {
        switch self {
        case .invalidInput(let text): return text
        case .network: return "无法连接服务，请检查网络后重试。"
        case .timeout: return "请求超时，请稍后重试。"
        case .cancelled: return "操作已取消。"
        case .invalidResponse: return "服务响应格式异常。"
        case .tooLarge: return "服务响应过大。"
        case .missingToken: return "登录成功但未返回令牌，请稍后重试。"
        case .captchaFailed: return "人机验证未完成，请重试。"
        case .storage: return "无法保存登录信息，请重试。"
        case .http(let status): return "服务请求失败（HTTP \(status)）"
        case .service(let code, let message): return "\(message)（\(code)）"
        }
    }
}

struct MGCar: Codable, Equatable { let vin: String }
struct MGSession: Codable, Equatable {
    let accountToken: String
    let vehicleToken: String?
    let subject: String
    let expiresAt: Date
    let cars: [MGCar]
    var expired: Bool { expiresAt <= Date() }
}

final class MGClient {
    typealias Transport = (URLRequest) async throws -> (Data, HTTPURLResponse)
    private let transport: Transport
    private let now: () -> Date
    private static let limit = 262_144

    init(transport: @escaping Transport = MGClient.defaultTransport(), now: @escaping () -> Date = Date.init) {
        self.transport = transport; self.now = now
    }

    static func defaultTransport() -> Transport {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 25
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.httpCookieAcceptPolicy = .never
        config.urlCredentialStorage = nil
        let session = URLSession(configuration: config)
        return { request in
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw MGError.invalidResponse }
            return (data, http)
        }
    }

    // Escapes strings exactly like JSON.stringify for the fields sent to the service.
    static func jsonString(_ text: String) -> String {
        var out = "\""
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5c: out += "\\\\"
            case 0x08: out += "\\b"
            case 0x0c: out += "\\f"
            case 0x0a: out += "\\n"
            case 0x0d: out += "\\r"
            case 0x09: out += "\\t"
            case 0..<0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
    static func jsonValue(_ value: Any) -> String {
        if let text = value as? String { return jsonString(text) }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            let d = number.doubleValue
            if d.isFinite {
                if d == d.rounded() && abs(d) < 1e15 { return String(Int64(d)) }
                return String(d)
            }
        }
        if value is NSNull { return "null" }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
           let text = String(data: data, encoding: .utf8) { return text }
        return "null"
    }
    static func objectJSON(_ fields: [(String, Any)]) -> String {
        "{" + fields.map { jsonString($0.0) + ":" + jsonValue($0.1) }.joined(separator: ",") + "}"
    }
    static func scalarString(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return number.boolValue ? "true" : "false" }
            let d = number.doubleValue
            if d.isFinite, d == d.rounded(), abs(d) < 1e15 { return String(Int64(d)) }
            return number.stringValue
        }
        return String(describing: value)
    }

    func request(path: String, fields: [(String, Any)], token: String? = nil) throws -> URLRequest {
        guard let url = URL(string: MGSign.base.absoluteString + path) else { throw MGError.invalidInput("服务地址无效") }
        let timestamp = MGSign.timestamp(now())
        let dataJSON = Self.objectJSON(fields)
        guard dataJSON.utf8.count <= Self.limit else { throw MGError.tooLarge }
        let signature = MGSign.signature(timestamp: timestamp, signedPath: path, dataJSON: dataJSON)
        var form = fields.map { (name: $0.0, value: Self.scalarString($0.1)) }
        form += [("appType", MGSign.appType), ("timestamp", timestamp), ("signedPath", path), ("signature", signature)]
        if let token = token { form.append(("token", token)) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.httpShouldHandleCookies = false
        request.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(MGSign.appType, forHTTPHeaderField: "appType")
        request.setValue(timestamp, forHTTPHeaderField: "timestamp")
        request.setValue(path, forHTTPHeaderField: "signedPath")
        request.setValue(signature, forHTTPHeaderField: "signature")
        if let token = token { request.setValue(token, forHTTPHeaderField: "token") }
        request.httpBody = MGSign.formURLEncoded(form)
        return request
    }

    func call(path: String, fields: [(String, Any)], token: String? = nil) async throws -> [String: Any] {
        let request = try self.request(path: path, fields: fields, token: token)
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport(request)
        } catch let error as MGError {
            throw error
        } catch let error as URLError {
            if error.code == .timedOut { throw MGError.timeout }
            if error.code == .cancelled { throw MGError.cancelled }
            throw MGError.network
        } catch is CancellationError {
            throw MGError.cancelled
        } catch {
            throw MGError.network
        }
        guard data.count <= Self.limit else { throw MGError.tooLarge }
        let object: Any
        if data.isEmpty { object = [String: Any]() }
        else {
            guard let parsed = try? JSONSerialization.jsonObject(with: data) else { throw MGError.invalidResponse }
            object = parsed
        }
        guard let payload = object as? [String: Any] else { throw MGError.invalidResponse }
        if let rejection = payload["err_resp"] as? [String: Any] {
            let rawCode: Any = rejection["code"] ?? "ERR"
            let code = String(Self.scalarString(rawCode).prefix(40))
            let rawMessage = (rejection["msg"] as? String) ?? (rejection["desc"] as? String) ?? "请求被拒绝"
            let message = rawMessage.components(separatedBy: .newlines).joined(separator: " ")
            throw MGError.service(code: code, message: String(message.prefix(160)))
        }
        guard (200..<300).contains(response.statusCode) else { throw MGError.http(response.statusCode) }
        return payload
    }

    static func findToken(_ node: Any, depth: Int = 0) -> String? {
        guard depth <= 5 else { return nil }
        if let array = node as? [Any] {
            for value in array { if let token = findToken(value, depth: depth + 1) { return token } }
            return nil
        }
        guard let dict = node as? [String: Any] else { return nil }
        let skip: Set<String> = ["signedpath", "apptype", "signature", "captchaid", "swaptoken", "vehicletoken", "refreshtoken"]
        for key in dict.keys.sorted() {
            if skip.contains(key.lowercased()) { continue }
            guard let value = dict[key] else { continue }
            let lower = key.lowercased()
            if let text = value as? String, text.utf16.count >= 16,
               lower.contains("token") || lower.contains("ticket") { return text }
            if let token = findToken(value, depth: depth + 1) { return token }
        }
        return nil
    }

    static func parseCars(_ payload: [String: Any]) -> [MGCar] {
        let body: Any = payload["data"] ?? payload
        let rows: [Any]
        if let list = body as? [Any] { rows = list }
        else if let object = body as? [String: Any] {
            rows = (object["list"] as? [Any]) ?? (object["vehicles"] as? [Any]) ?? (object["rows"] as? [Any]) ?? []
        } else { rows = [] }
        var result: [MGCar] = []
        for case let row as [String: Any] in rows.prefix(32) {
            let vin = (row["vin"] as? String) ?? (row["VIN"] as? String) ?? (row["vehicleVin"] as? String) ?? ""
            let trimmed = vin.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { result.append(MGCar(vin: trimmed)) }
        }
        return result
    }

    func sendCode(mobile: String, validation: String) async throws {
        guard let phone = MGSign.phone(mobile) else { throw MGError.invalidInput("请输入 11 位手机号") }
        let ticket = validation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ticket.isEmpty, ticket.utf8.count <= 16384 else { throw MGError.cancelled }
        _ = try await call(path: MGSign.paths.send, fields: [
            ("mobilePhone", phone), ("NECaptchaValidate", ticket),
            ("captchaId", MGSign.captchaId), ("brandCode", "2")
        ])
    }

    func login(mobile: String, code: String) async throws -> MGSession {
        guard let phone = MGSign.phone(mobile) else { throw MGError.invalidInput("请输入 11 位手机号") }
        guard let vcode = MGSign.code(code) else { throw MGError.invalidInput("请输入 4–8 位数字验证码") }
        let device = MGDevice.id()
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let payload = try await call(path: MGSign.paths.login, fields: [
            ("uuid", device), ("mobile_type", "iOS"), ("phone", phone), ("mobile_brand", "Apple"),
            ("app_version", "0.91.12"), ("deviceId", device), ("phoneName", "iPhone"),
            ("vcode", vcode), ("appType", MGSign.appType), ("sid", ""),
            ("platformType", "iOS"), ("brandCode", "2"), ("os_version", "\(version.majorVersion).\(version.minorVersion)")
        ])
        var token = Self.findToken(payload)
        var vehicleToken: String?
        if token == nil {
            var swap: [String: Any] = ["appType": MGSign.appType, "platformType": "iOS"]
            if let data = payload["data"] as? [String: Any] {
                for (key, value) in data {
                    if let text = value as? String { swap[key] = text }
                    else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { swap[key] = number }
                }
            }
            let fields = swap.keys.sorted().map { (name: $0, value: swap[$0]!) }
            let exchanged = try await call(path: MGSign.paths.exchange, fields: fields)
            token = Self.findToken(exchanged)
            if let data = exchanged["data"] as? [String: Any], let raw = data["swapToken"] as? String {
                let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                vehicleToken = trimmed.isEmpty ? nil : trimmed
            }
        }
        guard let accountToken = token else { throw MGError.missingToken }
        var cars: [MGCar] = []
        if let list = try? await call(path: MGSign.paths.vehicles, fields: [
            ("appType", MGSign.appType), ("platformType", "iOS")
        ], token: accountToken) { cars = Self.parseCars(list) }
        let label = MGSign.mask(phone) + (cars.isEmpty ? "" : " · \(cars.count) 台车")
        return MGSession(accountToken: accountToken, vehicleToken: vehicleToken, subject: label,
                         expiresAt: now().addingTimeInterval(86400), cars: cars)
    }
}

enum MGDevice {
    private static let key = "chejing.mg.device.id"
    static func id() -> String {
        if let saved = UserDefaults.standard.string(forKey: key),
           saved.count >= 16, saved.count <= 64,
           saved.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) { return saved }
        let fresh = (0..<16).map { _ in String(format: "%02X", UInt8.random(in: 0...255)) }.joined()
        UserDefaults.standard.set(fresh, forKey: key)
        return fresh
    }
}
