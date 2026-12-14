import Foundation
import Combine

@MainActor protocol SMSProvider: AnyObject {
    func presentChallenge() async throws
    func requestSMS(for mobile: String) async throws
    func verify(for mobile: String, code: String) async throws
    func cancel()
    func signOut()
}

@MainActor protocol SMSFlowDelegate: AnyObject {
    func smsFlow(_ flow: SMSFlow, setChallengeReturn handler: @escaping () -> Void)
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
    var remaining: Int { max(0, Int(ceil(nextSend - now()))) }
    var mobile: String? { MGSign.phone(phone) }
    var canSend: Bool { available && !busy && stage != .signedIn && remaining == 0 && mobile != nil }
    var canLogin: Bool { available && stage == .waiting && mobile != nil && MGSign.code(code) != nil }
    func syncStatus() {
        if stage == .signedIn || busy { return }
        phone = ""; code = ""; note = ""; nextSend = 0; stage = .idle
    }
    func edit(_ new: String) {
        guard phone != new, !busy, stage != .signedIn else { return }
        revision = UUID(); phone = String(new.prefix(24)); code = ""; stage = .idle; note = ""
    }
    func cancelInput() {
        guard stage != .signedIn else { return }
        revision = UUID(); provider?.cancel(); phone = ""; code = ""; note = ""; stage = .idle
    }
    func send() async {
        guard canSend, let number = mobile, let provider = provider else { return }
        let id = UUID(); revision = id; code = ""; note = ""; stage = .humanCheck
        log.record(.login, .detail, "开始人机验证")
        do {
            if let delegate = provider as? SMSFlowDelegate {
                delegate.smsFlow(self) { [weak self] in
                    if let self = self, self.stage == .humanCheck, id == self.revision { self.cancelInput() }
                }
            }
            try await provider.presentChallenge()
            if let delegate = provider as? SMSFlowDelegate { delegate.smsFlow(self, setChallengeReturn: nil) }
            guard id == revision else { return }
            stage = .sending
            try await provider.requestSMS(for: number)
            guard id == revision else { return }
            nextSend = now() + 60; stage = .waiting; note = "发码请求已提交，请查看短信。"
            log.record(.login, .normal, "发码请求已返回")
        } catch {
            if let delegate = provider as? SMSFlowDelegate { delegate.smsFlow(self, setChallengeReturn: nil) }
            guard id == revision else { return }
            if stage == .humanCheck && (error as? MGError) == .cancelled {
                note = "已取消人机验证，未请求短信。"; stage = .idle
                log.record(.login, .detail, "已取消人机验证")
                return
            }
            note = (error as? LocalizedError)?.errorDescription ?? "未确认短信发送，请稍后重试。"
            stage = .idle; log.record(.login, .error, "人机验证或短信发送未完成")
        }
    }
    func submit() async {
        guard canLogin, let number = mobile, let provider = provider, let input = MGSign.code(code) else { return }
        let id = UUID(); revision = id; stage = .verifying; note = ""; code = ""
        do {
            try await provider.verify(for: number, code: input)
            guard id == revision else { return }
            phone = ""; stage = .signedIn; log.record(.login, .normal, "短信登录已确认")
        } catch {
            guard id == revision else { return }
            stage = .waiting
            note = (error as? LocalizedError)?.errorDescription ?? "登录未完成，请检查验证码或重新获取。"
            log.record(.login, .error, "短信登录未完成")
        }
    }
    func signOut() {
        provider?.signOut(); stage = .idle; phone = ""; code = ""; note = ""; nextSend = 0
        log.record(.login, .normal, "退出账号")
    }
}
