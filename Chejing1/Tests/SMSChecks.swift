import Foundation
import CryptoKit

@MainActor final class Fixture: SMSProvider {
    var fail = 0, sent = 0
    var onSend: (() -> Void)?
    func presentChallenge() async throws { if fail == 1 { throw CancellationError() } }
    func requestSMS(for mobile: String) async throws {
        if fail == 2 { throw CancellationError() }; sent += 1; onSend?()
    }
    func verify(for mobile: String, code: String) async throws { if fail == 3 { throw CancellationError() } }
    func cancel() {}
    func signOut() {}
}

@main struct SMSChecks {
    @MainActor static func main() async throws {
        let log = LogStore(path: ":memory:")
        let disabled = SMSFlow(log: log)
        disabled.edit("13000000000"); await disabled.send()
        precondition(!disabled.canSend && disabled.stage == .idle && disabled.note.isEmpty)
        var clock = 100.0
        let p = Fixture(), phone = "+86 130 0000 0000"
        let f = SMSFlow(provider: p, log: log, now: { clock })
        f.edit("1"); precondition(!f.canSend)
        f.edit(phone); precondition(f.canSend)
        for i in 1...2 { p.fail = i; await f.send(); precondition(f.remaining == 0 && f.stage == .idle && p.sent == 0) }
        p.fail = 0; await f.send(); await f.send(); precondition(f.remaining == 60 && p.sent == 1)
        f.code = "abcde"; precondition(!f.canLogin)
        f.code = "202020"; f.edit("13900000000"); precondition(f.code.isEmpty && !f.canLogin && !f.canSend)
        clock += 60; await f.send(); f.code = "202020"; precondition(f.canLogin)
        p.fail = 3; await f.submit(); precondition(f.stage == .waiting && f.code.isEmpty)
        p.fail = 0; f.code = "202020"; await f.submit(); precondition(f.stage == .signedIn && f.phone.isEmpty)
        f.signOut(); clock += 61; f.edit(phone); p.onSend = { f.cancelInput() }; await f.send(); precondition(f.stage == .idle && f.note.isEmpty && p.sent == 3)
        precondition(!LogStore.exportText(log.entries()).contains("202020"))
        // Known signature and form samples generated from the 0.6.2 mgsign.js/auth.js.
        let data = #"{"appType":"mgapp","brandCode":"2","captchaId":"b4800c43901c4113856a95938560ae0a","mobilePhone":"13800138000","NECaptchaValidate":"abc+/=~ xyz"}"#
        precondition(MGSign.signature(timestamp: "1700000000000", signedPath: MGSign.paths.send, dataJSON: data) == "Qp-5DS0sqXenarm7hVZYoq0yqP_UZ1RFyUEBmLmOgR4")
        let ordered = #"{"brandCode":"2","captchaId":"b4800c43901c4113856a95938560ae0a","mobilePhone":"13800138000","NECaptchaValidate":"abc+/=~ xyz"}"#
        precondition(MGSign.signature(timestamp: "1700000000000", signedPath: MGSign.paths.send, dataJSON: ordered) == "E-UYc85JdvgK79dewDdCD8oeGj4pFZod2Gk9SP-3Mk4")
        let form = String(data: MGSign.formURLEncoded([("mobilePhone", "13800138000"), ("NECaptchaValidate", "abc+/=~ xyz")]), encoding: .utf8)
        precondition(form == "mobilePhone=13800138000&NECaptchaValidate=abc%2B%2F%3D%7E+xyz")
        let fixtureData = Data([0x7b,0x7d])
        precondition(try JSONSerialization.jsonObject(with: fixtureData) is [String: Any])
        let client = MGClient(transport: { request in
            precondition(request.url?.absoluteString.hasPrefix("https://mp.ebanma.com/app-mp/") == true)
            precondition((request.httpBody?.count ?? 10000) < 10000)
            return (try JSONSerialization.data(withJSONObject: ["data": ["token": "temporary"]]), HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!)
        }, now: { Date(timeIntervalSince1970: 1700000000) })
        do { _ = try await client.sendCode(mobile: "13800138000", validation: "valid"); preconditionFailure() } catch MGError.http(401) { }
        print("SMSChecks passed")
    }
}
