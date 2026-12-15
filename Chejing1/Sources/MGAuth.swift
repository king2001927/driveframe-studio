import Foundation
import CryptoKit
import Security

enum MGAuthError: Error, LocalizedError, Equatable {
    case badConfiguration
    case invalidInput(String)
    case missingChallenge
    case rejected(code: String, message: String)
    case missingToken
    case malformedResponse
    case transport(String)
    case cancelled
    case keychain
    var errorDescription: String? {
        switch self {
        case .badConfiguration: return "登录服务配置不完整"
        case .invalidInput(let text): return text
        case .missingChallenge: return "请先完成人机验证"
        case .rejected(let code, let message):
            if let known = Self.codes[code] { return known }
            return message.isEmpty ? "登录服务拒绝了请求。" : "登录服务提示：\(message)"
        case .missingToken: return "登录已响应，但没有返回可用的账号令牌。"
        case .malformedResponse: return "登录服务返回了无法识别的数据。"
        case .transport(let text): return text
        case .cancelled: return "操作已取消。"
        case .keychain: return "无法在本机安全保存登录信息。"
        }
    }
    private static let codes = ["10500":"验证码错误或已过期。", "10001":"手机号格式不正确。",
        "14101":"登录已失效，请重新登录。", "14102":"账号没有读取该车辆的权限。", "14108":"会话已过期，请重新登录。"]
}
struct MGAuthConfig: Codable, Equatable {
    let endpoint: String
    let signingKey: String
    let captchaID: String
    let appType: String
    init(endpoint: String, signingKey: String, captchaID: String, appType: String = "mgapp") {
        self.endpoint = endpoint; self.signingKey = signingKey; self.captchaID = captchaID; self.appType = appType
    }
    static func normalize(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in:.whitespacesAndNewlines)
        guard var parts = URLComponents(string:value), parts.scheme == "https", parts.user == nil,
              parts.password == nil, parts.query == nil, parts.fragment == nil,
              let host = parts.host, !host.isEmpty else { return nil }
        var path = parts.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        parts.percentEncodedPath = path
        guard let result = parts.url?.absoluteString else { return nil }
        return result
    }
    var isValid: Bool {
        Self.normalize(endpoint) == endpoint && !signingKey.isEmpty && !captchaID.isEmpty && appType == "mgapp"
            && signingKey.utf8.count <= 512 && captchaID.utf8.count <= 256
    }
    func endpointURL(_ path: String) -> URL? {
        guard isValid, let base = URL(string:endpoint), let url = URL(string:path, relativeTo:base)?.absoluteURL else { return nil }
        return url.host == base.host && url.scheme == "https" ? url : nil
    }
}
enum MGKeychain {
    private static let service = "app.chejing.auth"
    static func readData(_ account: String) -> Data? {
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service,
            kSecAttrAccount as String:account, kSecReturnData as String:true, kSecMatchLimit as String:kSecMatchLimitOne]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }
    @discardableResult static func writeData(_ data: Data, account: String) -> Bool {
        let base: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service, kSecAttrAccount as String:account]
        let status = SecItemUpdate(base as CFDictionary, [kSecValueData as String:data] as CFDictionary)
        if status == errSecItemNotFound {
            var add = base; add[kSecValueData as String] = data
            return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
    static func delete(account: String) {
        let query: [String:Any] = [kSecClass as String:kSecClassGenericPassword, kSecAttrService as String:service, kSecAttrAccount as String:account]
        SecItemDelete(query as CFDictionary)
    }
}
enum MGAuthConfigStore {
    private static let account = "sms-provider-config"
    static func load() -> MGAuthConfig? {
        guard let data = MGKeychain.readData(account), let config = try? JSONDecoder().decode(MGAuthConfig.self, from:data), config.isValid else { return nil }
        return config
    }
    @discardableResult static func save(_ config: MGAuthConfig) -> Bool {
        guard config.isValid, let data = try? JSONEncoder().encode(config) else { return false }
        return MGKeychain.writeData(data, account:account)
    }
    static func delete() { MGKeychain.delete(account:account) }
}
struct MGAuthAccount: Equatable {
    let accountToken: String
    let swapToken: String?
    let vehicles: [[String:String]]
}
enum MGAccountStore {
    private static let account = "sms-account-session"
    static func load() -> MGAuthAccount? {
        guard let data = MGKeychain.readData(account), let root = try? JSONSerialization.jsonObject(with:data) as? [String:Any],
              let token = root["accountToken"] as? String, !token.isEmpty else { return nil }
        return MGAuthAccount(accountToken:token, swapToken:root["swapToken"] as? String, vehicles: root["vehicles"] as? [[String:String]] ?? [])
    }
    @discardableResult static func save(_ session: MGAuthAccount) -> Bool {
        var root: [String:Any] = ["accountToken":session.accountToken, "vehicles":session.vehicles]
        if let token = session.swapToken { root["swapToken"] = token }
        guard let data = try? JSONSerialization.data(withJSONObject:root) else { return false }
        return MGKeychain.writeData(data, account:account)
    }
    static func clear() { MGKeychain.delete(account:account) }
}
enum MGAuthSignature {
    static func canonicalJSON(_ fields: [String:String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(fields) else { return "{}" }
        return String(decoding:data, as:UTF8.self)
    }
    static func base64url(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of:"+", with:"-").replacingOccurrences(of:"/", with:"_").replacingOccurrences(of:"=", with:"")
    }
    static func sign(path: String, dataJSON: String, timestamp: String, key: String, appType: String) throws -> String {
        guard !key.isEmpty else { throw MGAuthError.badConfiguration }
        let text = [appType, timestamp, path, dataJSON].sorted().joined()
        let mac = HMAC<SHA256>.authenticationCode(for:Data(text.utf8), using:SymmetricKey(data:Data(key.utf8)))
        return base64url(Data(mac))
    }
    static func formEncode(_ fields: [String:String]) -> String {
        func escape(_ text: String) -> String {
            text.utf8.map { byte in
                if (byte >= 48 && byte <= 57) || (byte >= 65 && byte <= 90) || (byte >= 97 && byte <= 122) || byte == 45 || byte == 46 || byte == 95 || byte == 126 {
                    return String(decoding: [byte], as: UTF8.self)
                }
                return String(format:"%%%02X", byte)
            }.joined()
        }
        return fields.keys.sorted().map { escape($0) + "=" + escape(fields[$0]!) }.joined(separator:"&")
    }
}
struct MGAuthSignedRequest {
    let url: URL
    let headers: [String:String]
    let body: Data
    static func build(config: MGAuthConfig, path: String, fields: [String:String], timestamp: String, token: String?) throws -> MGAuthSignedRequest {
        guard let url = config.endpointURL(path) else { throw MGAuthError.badConfiguration }
        let json = MGAuthSignature.canonicalJSON(fields)
        let signature = try MGAuthSignature.sign(path:path, dataJSON:json, timestamp:timestamp, key:config.signingKey, appType:config.appType)
        var headers = ["Content-Type":"application/x-www-form-urlencoded; charset=UTF-8", "Accept":"application/json"]
        headers["appType"] = config.appType; headers["timestamp"] = timestamp; headers["signedPath"] = path; headers["signature"] = signature
        if let token { headers["token"] = token }
        var body = fields
        body["appType"] = config.appType; body["timestamp"] = timestamp; body["signedPath"] = path; body["signature"] = signature
        guard let data = MGAuthSignature.formEncode(body).data(using:.utf8) else { throw MGAuthError.badConfiguration }
        return MGAuthSignedRequest(url:url, headers:headers, body:data)
    }
}
enum MGAuthPaths: String {
    case sendCode = "/app-mp/uais/1.1/graphicVerificationV2"
    case login = "/app-mp/uais/1.0/quickLoginByVcodeV2"
    case exchange = "/app-mp/user/1.1/getOutSideServiceToken"
    case vehicles = "/app-mp/user/1.0/findSimpleBoundVehicleList"
}
enum MGAuthResponse {
    static func findToken(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let dictionary = value as? [String:Any] {
            for key in dictionary.keys.sorted() {
                guard !["signedPath","appType","signature","captchaId"].contains(key) else { continue }
                let lower = key.lowercased()
                if lower.contains("token") || lower.contains("ticket"), let text = dictionary[key] as? String, text.count >= 16 {
                    return text
                }
                if let nested = findToken(dictionary[key]) { return nested }
            }
        } else if let list = value as? [Any] {
            for item in list { if let nested = findToken(item) { return nested } }
        }
        return nil
    }
    static func decode(_ data: Data, status: Int) throws -> [String:Any] {
        guard data.count <= 262144 else { throw MGAuthError.malformedResponse }
        guard let object = try? JSONSerialization.jsonObject(with:data), let dictionary = object as? [String:Any] else { throw MGAuthError.malformedResponse }
        if let rejection = dictionary["err_resp"] as? [String:Any] {
            let code = rejection["code"].map { String(describing:$0) } ?? ""
            var message = (rejection["msg"] as? String) ?? (rejection["desc"] as? String) ?? ""
            message = String(message.prefix(160)).filter { !$0.isNewline && !$0.isControlCharacter }
            throw MGAuthError.rejected(code:code, message:message)
        }
        guard status == 200 else { throw MGAuthError.transport("登录服务暂时不可用（HTTP \(status)），请稍后重试。") }
        return dictionary
    }
    static func vehicles(in response: [String:Any]) -> [[String:String]] {
        let root: Any = response["data"] ?? response
        let rows: [Any]
        if let list = root as? [Any] { rows = list }
        else if let object = root as? [String:Any] {
            rows = (object["list"] ?? object["vehicles"] ?? object["rows"]) as? [Any] ?? []
        } else { rows = [] }
        return rows.compactMap { row in
            guard let item = row as? [String:Any] else { return nil }
            return item.reduce(into:[String:String]()) { result, pair in
                if let text = pair.value as? String { result[pair.key] = text }
                else if let number = pair.value as? NSNumber { result[pair.key] = number.stringValue }
            }
        }
    }
}
private extension Character { var isControlCharacter: Bool { unicodeScalars.allSatisfy { $0.value < 32 || $0.value == 127 } } }
@MainActor protocol MGAuthTransport: AnyObject {
    func send(path: String, fields: [String:String], token: String?) async throws -> [String:Any]
}
@MainActor final class MGAuthHTTPTransport: MGAuthTransport {
    let config: MGAuthConfig
    let log: LogStore
    let session: URLSession
    init(config: MGAuthConfig, log: LogStore) {
        self.config = config; self.log = log
        let settings = URLSessionConfiguration.ephemeral
        settings.timeoutIntervalForRequest = 20
        settings.timeoutIntervalForResource = 25
        session = URLSession(configuration:settings)
    }
    func send(path: String, fields: [String:String], token: String?) async throws -> [String:Any] {
        let request = try MGAuthSignedRequest.build(config:config, path:path, fields:fields,
            timestamp:String(Int(Date().timeIntervalSince1970 * 1000)), token:token)
        var urlRequest = URLRequest(url:request.url)
        urlRequest.httpMethod = "POST"; urlRequest.httpBody = request.body
        for (key, value) in request.headers { urlRequest.setValue(value, forHTTPHeaderField:key) }
        let trace = LogStore.Trace()
        log.record(.login, .detail, "请求账号服务", code:"AUTH_REQUEST", trace:trace)
        let result: (Data, URLResponse)
        do { result = try await session.data(for:urlRequest) }
        catch let error as URLError {
            let message = error.code == .timedOut ? "登录请求超时，请重试。" : "无法连接登录服务，请检查网络。"
            log.record(.login, .error, "账号服务网络请求失败", code:"AUTH_NETWORK_FAILED", trace:trace)
            throw MGAuthError.transport(message)
        }
        let data = result.0, response = result.1
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        log.record(.login, .detail, "账号服务已响应", code:"AUTH_RESPONSE", trace:trace, http:status)
        let payload: [String:Any]
        do { payload = try MGAuthResponse.decode(data, status:status) }
        catch {
            if case MGAuthError.rejected = error {
                log.record(.login, .error, "账号服务拒绝请求", code:"AUTH_REJECTED", trace:trace, http:status)
            } else {
                log.record(.login, .error, "账号服务响应格式异常", code:"AUTH_MALFORMED", trace:trace, http:status)
            }
            throw error
        }
        return payload
    }
}
@MainActor final class MGAuthService {
    let config: MGAuthConfig
    let transport: MGAuthTransport
    init(config: MGAuthConfig, transport: MGAuthTransport) { self.config = config; self.transport = transport }
    func sendCode(mobile: String, challenge: String) async throws {
        guard !challenge.isEmpty, challenge.utf8.count <= 16384 else { throw MGAuthError.missingChallenge }
        _ = try await transport.send(path:MGAuthPaths.sendCode.rawValue, fields:[
            "mobilePhone":mobile, "NECaptchaValidate":challenge, "captchaId":config.captchaID, "brandCode":"2"
        ], token:nil)
    }
    func login(mobile: String, code: String) async throws -> MGAuthAccount {
        let device = MGAuthDevice.identifier
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(version.majorVersion).\(version.minorVersion)"
        let response = try await transport.send(path:MGAuthPaths.login.rawValue, fields:[
            "uuid":device, "mobile_type":"iOS", "phone":mobile, "mobile_brand":"Apple",
            "app_version":"0.91.12", "deviceId":device, "phoneName":"iPhone", "vcode":code,
            "appType":config.appType, "sid":"", "platformType":"iOS", "brandCode":"2", "os_version":os
        ], token:nil)
        var token = MGAuthResponse.findToken(response)
        var swap = ((response["data"] as? [String:Any])?["swapToken"] as? String)?.trimmingCharacters(in:.whitespaces)
        if token == nil {
            var fields = ["appType":config.appType, "platformType":"iOS"]
            if let data = response["data"] as? [String:Any] {
                for (key, value) in data {
                    guard let text = value as? String ?? (value as? NSNumber)?.stringValue else { continue }
                    fields[key] = text
                }
            }
            let exchanged = try await transport.send(path:MGAuthPaths.exchange.rawValue, fields:fields, token:nil)
            token = MGAuthResponse.findToken(exchanged)
            if let value = (exchanged["data"] as? [String:Any])?["swapToken"] as? String { swap = value }
        }
        guard let token, !token.isEmpty else { throw MGAuthError.missingToken }
        var vehicles: [[String:String]] = []
        if let list = try? await transport.send(path:MGAuthPaths.vehicles.rawValue,
            fields:["appType":config.appType, "platformType":"iOS"], token:token) {
            vehicles = MGAuthResponse.vehicles(in:list)
        }
        return MGAuthAccount(accountToken:token, swapToken:swap, vehicles:vehicles)
    }
}
@MainActor enum MGAuthDevice {
    static var identifier: String {
        let key = "chejing.mg.device"
        if let old = UserDefaults.standard.string(forKey:key), old.count >= 16, old.count <= 64 { return old }
        let value = UUID().uuidString.replacingOccurrences(of:"-", with:"").uppercased()
        UserDefaults.standard.set(value, forKey:key)
        return value
    }
}
