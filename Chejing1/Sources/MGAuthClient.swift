import Foundation
import UIKit
import Combine

@MainActor final class MGAuthChallengeGateway: ObservableObject {
    struct Request: Identifiable {
        let id = UUID()
        let captchaID: String
    }
    static let shared = MGAuthChallengeGateway()
    @Published var request: Request? {
        didSet { if request != nil { logChallenge("等待用户完成人机验证") } }
    }
    private var continuation: CheckedContinuation<String, Error>?
    private var challenge: (value: String, issued: Date)? {
        didSet { if challenge != nil { logChallenge("已取得人机验证结果") } }
    }

    func present(captchaID: String) async throws -> String {
        guard captchaID.utf8.count <= 256, !captchaID.isEmpty else { throw MGAuthError.badConfiguration }
        let token = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            self.continuation = continuation
            self.request = Request(captchaID:captchaID)
        }
        guard token.utf8.count <= 16384, !token.isEmpty else { throw MGAuthError.missingChallenge }
        challenge = (token, Date())
        return token
    }
    func takeChallenge() throws -> String {
        guard let current = challenge, Date().timeIntervalSince(current.issued) <= 150 else {
            challenge = nil; throw MGAuthError.missingChallenge
        }
        challenge = nil
        return current.value
    }
    func clearChallenge() { challenge = nil }
    func resolve(_ result: Result<String, MGAuthError>) {
        guard let pending = continuation else { request = nil; return }
        continuation = nil
        request = nil
        pending.resume(with:result.mapError { $0 as Error })
    }
    func cancel() { resolve(.failure(MGAuthError.cancelled)) }
    private func logChallenge(_ event: StaticString) {
        LogStore.shared.record(.login, .detail, event, code: "CHALLENGE_STATE")
    }
}

@MainActor final class MGAuthClient: SMSProvider {
    let config: MGAuthConfig
    let service: MGAuthService
    private let gateway: MGAuthChallengeGateway
    private let log: LogStore

    static func configured(log: LogStore = .shared) -> MGAuthClient? {
        guard let config = MGAuthConfigStore.load() else { return nil }
        return MGAuthClient(config:config, log:log)
    }
    init(config: MGAuthConfig, log: LogStore = .shared) {
        self.config = config; self.log = log; self.gateway = MGAuthChallengeGateway.shared
        self.service = MGAuthService(config:config, transport:MGAuthHTTPTransport(config:config, log:log))
    }
    func presentChallenge() async throws {
        gateway.clearChallenge()
        _ = try await gateway.present(captchaID:config.captchaID)
    }
    func requestSMS(for mobile: String) async throws {
        let validation = try gateway.takeChallenge()
        do { try await service.sendCode(mobile:mobile, challenge:validation) }
        catch {
            log.record(.login, .error, "发码请求被拒绝或失败", code:"SMS_SEND_FAILED")
            throw error
        }
    }
    func verify(for mobile: String, code: String) async throws {
        let result = try await service.login(mobile:mobile, code:code)
        guard MGAccountStore.save(result) else {
            log.record(.login, .error, "账号会话无法安全保存", code:"SESSION_SAVE_FAILED")
            throw MGAuthError.keychain
        }
    }
    func cancel() {
        gateway.cancel()
        gateway.clearChallenge()
    }
    func signOut() {
        MGAccountStore.clear()
        gateway.clearChallenge()
    }
}
