import Foundation
import Combine

// The authorized provider owns challenge presentation, delivery, verification and account state.
// No credentials, SDK receipts or server text enter the UI, preferences or diagnostics.
@MainActor protocol SMSProvider: AnyObject {
    func presentChallenge() async throws
    func requestSMS(for mobile: String) async throws
    func verify(for mobile: String, code: String) async throws
    func cancel()
    func signOut()
}

@MainActor final class SMSFlow: ObservableObject {
    enum Stage { case idle, humanCheck, sending, waiting, verifying, signedIn }
    @Published private(set) var stage = Stage.idle
    @Published private(set) var note = ""
    @Published private(set) var phone = ""
    @Published var code = ""
    @Published private(set) var nextSend: TimeInterval = 0
    private var revision = UUID()
    private let provider: SMSProvider?
    private let now: () -> TimeInterval
    private let log: LogStore
    init(provider: SMSProvider? = nil, log: LogStore = .shared, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.provider = provider; self.log = log; self.now = now
    }
    var available: Bool { provider != nil }
    var busy: Bool { stage == .humanCheck || stage == .sending || stage == .verifying }
    var remaining: Int { max(0,Int(ceil(nextSend - now()))) }
    var mobile: String? {
        var n = phone.filter { !" -()".contains($0) }
        if n.hasPrefix("+86") { n = String(n.dropFirst(3)) }
        guard n.utf8.count == 11, n.first == "1", n.utf8.allSatisfy({ (48...57).contains($0) }),
              (51...57).contains(n.utf8.dropFirst().first ?? 0) else { return nil }
        return n
    }
    var canSend: Bool { available && !busy && stage != .signedIn && remaining == 0 && mobile != nil }
    var canLogin: Bool { available && stage == .waiting && mobile != nil && (4...8).contains(code.utf8.count) && code.utf8.allSatisfy { (48...57).contains($0) } }
    func edit(_ new: String) {
        guard phone != new, !busy, stage != .signedIn else { return }
        revision = UUID(); phone = String(new.prefix(24)); code = ""; stage = .idle; note = ""
    }
    func cancelInput() {
        guard stage != .signedIn else { return }
        revision = UUID(); provider?.cancel(); phone = ""; code = ""; note = ""; stage = .idle
    }
    func send() async {
        guard canSend, let number = mobile, let provider else { return }
        let trace = LogStore.Trace()
        let id = UUID(); revision = id; code = ""; note = ""; stage = .humanCheck
        log.record(.login,.detail,"开始人机验证",code:"CHALLENGE_BEGIN",trace:trace)
        do {
            try await provider.presentChallenge()
            guard id == revision else { return }
            stage = .sending
            log.record(.login,.detail,"人机验证已通过",code:"CHALLENGE_OK",trace:trace)
            try await provider.requestSMS(for:number)
            guard id == revision else { return }
            nextSend = now() + 60; stage = .waiting; note = "验证码已发送，请查看短信。"
            log.record(.login,.normal,"发码请求已确认",code:"SMS_SEND_OK",trace:trace)
        } catch {
            guard id == revision else { return }
            note = stage == .humanCheck ? "未完成人机验证，未请求短信。" : "未确认短信发送，请稍后重试。"
            if stage == .humanCheck {
                log.record(.login,.error,"人机验证未完成，未请求短信",code:"CHALLENGE_FAILED",trace:trace)
            } else {
                log.record(.login,.error,"发码请求未确认",code:"SMS_SEND_FAILED",trace:trace)
            }
            stage = .idle
        }
    }
    func submit() async {
        guard canLogin, let number = mobile, let provider else { return }
        let trace = LogStore.Trace()
        let id = UUID(); revision = id; stage = .verifying; note = ""
        let input = code; code = ""
        do {
            try await provider.verify(for:number,code:input)
            guard id == revision else { return }
            phone = ""; stage = .signedIn; log.record(.login,.normal,"短信登录已确认",code:"SIGN_IN_OK",trace:trace)
        } catch {
            guard id == revision else { return }
            stage = .waiting; note = "登录未完成，请检查验证码或重新获取。"
            log.record(.login,.error,"短信登录未完成",code:"SIGN_IN_FAILED",trace:trace)
        }
    }
    func signOut() {
        provider?.signOut(); stage = .idle; cancelInput(); log.record(.login,.normal,"退出账号")
    }
}
