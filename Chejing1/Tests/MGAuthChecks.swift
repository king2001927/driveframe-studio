import Foundation

@MainActor final class MockAuthTransport: MGAuthTransport {
    var handler: (String, [String:String], String?) throws -> [String:Any] = { _,_,_ in [:] }
    var calls: [(String, [String:String], String?)] = []
    func send(path: String, fields: [String:String], token: String?) async throws -> [String:Any] {
        calls.append((path, fields, token))
        return try handler(path, fields, token)
    }
}

@main struct MGAuthChecks {
    @MainActor static func main() async throws {
        let base = "https://mp.ebanma.com"
        precondition(MGAuthConfig.normalize("  https://mp.ebanma.com/  ") == base)
        precondition(MGAuthConfig.normalize("http://mp.ebanma.com") == nil)
        precondition(MGAuthConfig.normalize("https://user:pw@mp.ebanma.com") == nil)
        precondition(MGAuthConfig.normalize("https://mp.ebanma.com?token=x") == nil)
        let config = MGAuthConfig(endpoint:base, signingKey:"test-dummy-key-not-production", captchaID:"test-captcha")
        precondition(config.isValid && config.endpointURL(MGAuthPaths.sendCode.rawValue)?.path == MGAuthPaths.sendCode.rawValue)

        let fields = ["mobilePhone":"13000000000","NECaptchaValidate":"challenge-token","captchaId":"test-captcha","brandCode":"2"]
        let json = MGAuthSignature.canonicalJSON(fields)
        let timestamp = "1765756800000"
        precondition(json == "{\"NECaptchaValidate\":\"challenge-token\",\"brandCode\":\"2\",\"captchaId\":\"test-captcha\",\"mobilePhone\":\"13000000000\"}")
        let signature = try MGAuthSignature.sign(path:MGAuthPaths.sendCode.rawValue, dataJSON:json, timestamp:timestamp, key:config.signingKey, appType:"mgapp")
        precondition(signature == "Pkn-clIDhOSwV3Z84VMdyl-alZCeXaFpjJhhfsyg-WI")
        let signed = try MGAuthSignedRequest.build(config:config, path:MGAuthPaths.sendCode.rawValue, fields:fields, timestamp:timestamp, token:nil)
        precondition(signed.headers["signature"] == signature && signed.headers["appType"] == "mgapp")
        precondition(signed.headers["signedPath"] == MGAuthPaths.sendCode.rawValue && signed.headers["timestamp"] == timestamp)
        let body = String(decoding:signed.body, as:UTF8.self)
        precondition(body.contains("signature=\(signature)"))
        precondition(!body.contains(config.signingKey) && signed.headers.values.allSatisfy { !$0.contains(config.signingKey) })
        precondition(!body.contains("challenge-token"))
        let withToken = try MGAuthSignedRequest.build(config:config, path:MGAuthPaths.vehicles.rawValue, fields:[:], timestamp:timestamp, token:"dummy-token")
        precondition(withToken.headers["token"] == "dummy-token" && withToken.body.count > 0 && withToken.headers["signature"] != signature)

        precondition(MGAuthResponse.findToken(["data":["accountToken":"account-token-1234567890"]]) == "account-token-1234567890")
        precondition(MGAuthResponse.findToken(["message":"12345678901234567890"]) == nil)
        precondition(MGAuthResponse.findToken(["data":["ticket":"ticket-value-1234567890"]]) == "ticket-value-1234567890")
        let rejectedData = Data("{\"err_resp\":{\"code\":10500,\"msg\":\"invalid code\"}}".utf8)
        do { _ = try MGAuthResponse.decode(rejectedData, status:200); preconditionFailure("error response accepted") }
        catch let error as MGAuthError {
            precondition(error == .rejected(code:"10500", message:"invalid code"))
            precondition(error.errorDescription == "验证码错误或已过期。")
        }
        do { _ = try MGAuthResponse.decode(Data("{}".utf8), status:503); preconditionFailure("HTTP error accepted") }
        catch let error as MGAuthError { precondition(error != .malformedResponse) }
        precondition(throwsAuthError { try MGAuthResponse.decode(Data("not json".utf8), status:200) })

        let transport = MockAuthTransport()
        let service = MGAuthService(config:config, transport:transport)
        transport.handler = { path, fields, token in
            precondition(path == MGAuthPaths.sendCode.rawValue && token == nil)
            precondition(fields == ["mobilePhone":"13000000000","NECaptchaValidate":"challenge-token","captchaId":"test-captcha","brandCode":"2"])
            return [:]
        }
        try await service.sendCode(mobile:"13000000000", challenge:"challenge-token")

        transport.calls = []
        transport.handler = { path, fields, token in
            if path == MGAuthPaths.login.rawValue {
                precondition(fields["phone"] == "13000000000" && fields["vcode"] == "202020" && fields["brandCode"] == "2")
                precondition(fields["uuid"] == fields["deviceId"] && fields["appType"] == "mgapp")
                return ["data":["token":"account-token-1234567890","swapToken":"swap-token-1234567890"]]
            }
            if path == MGAuthPaths.vehicles.rawValue {
                precondition(token == "account-token-1234567890")
                return ["data":["list":[["vin":"LSJW74C97NZ123456","name":"MG7","count":2]]]]
            }
            preconditionFailure("unexpected endpoint \(path)")
        }
        let direct = try await service.login(mobile:"13000000000", code:"202020")
        precondition(direct.accountToken == "account-token-1234567890" && direct.swapToken == "swap-token-1234567890")
        precondition(direct.vehicles.first?["vin"] == "LSJW74C97NZ123456" && direct.vehicles.first?["count"] == "2")
        precondition(transport.calls.map { $0.0 } == [MGAuthPaths.login.rawValue, MGAuthPaths.vehicles.rawValue])

        transport.calls = []
        transport.handler = { path, fields, token in
            if path == MGAuthPaths.login.rawValue { return ["data":["code":"next-step"]] }
            if path == MGAuthPaths.exchange.rawValue {
                precondition(token == nil && fields["code"] == "next-step" && fields["platformType"] == "iOS" && fields["appType"] == "mgapp")
                return ["data":["token":"account-token-abcdefghijkl","swapToken":"swap-token-abcdefghijkl"]]
            }
            if path == MGAuthPaths.vehicles.rawValue {
                precondition(token == "account-token-abcdefghijkl")
                return ["data":[]]
            }
            preconditionFailure("unexpected endpoint \(path)")
        }
        let exchanged = try await service.login(mobile:"13000000000", code:"202020")
        precondition(exchanged.accountToken == "account-token-abcdefghijkl" && exchanged.swapToken == "swap-token-abcdefghijkl")
        precondition(exchanged.vehicles.isEmpty)
        precondition(transport.calls.map { $0.0 } == [MGAuthPaths.login.rawValue, MGAuthPaths.exchange.rawValue, MGAuthPaths.vehicles.rawValue])

        transport.calls = []
        transport.handler = { path,_,_ in path == MGAuthPaths.login.rawValue ? ["data":["code":"only"]] : ["data":["unrelated":"x"]] }
        do { _ = try await service.login(mobile:"13000000000", code:"202020"); preconditionFailure("accepted missing token") }
        catch let error as MGAuthError { precondition(error == .missingToken) }
        do { try await service.sendCode(mobile:"13000000000", challenge:""); preconditionFailure("sent without challenge") }
        catch let error as MGAuthError { precondition(error == .missingChallenge) }
        print("PASS MGAuth: endpoint normalization, fixed HMAC signature, signed fields, token header, direct and exchanged login, vehicles, malformed response and errors")
    }
    @MainActor static func throwsAuthError(_ operation: () throws -> Any) -> Bool {
        do { _ = try operation(); return true } catch { return error is MGAuthError }
    }
}
