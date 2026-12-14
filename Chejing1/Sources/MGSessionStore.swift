import Foundation
import CryptoKit
import Security

// Credentials stay in the Keychain. Status snapshots and logs contain no tokens or VIN.
final class MGKeychain {
    private let service = "app.chejing.native.mgsession.v1"
    private let name = "current"
    private func query() -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: name]
    }
    func save(_ session: MGSession) throws {
        let data = try JSONEncoder().encode(session)
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let s = SecItemUpdate(query() as CFDictionary, attrs as CFDictionary)
        if s == errSecItemNotFound {
            var item = query(); for (k, v) in attrs { item[k] = v }
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw MGError.storage }
        } else if s != errSecSuccess { throw MGError.storage }
        guard try load() == session else { throw MGError.storage }
    }
    func load() throws -> MGSession? {
        var q = query(); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data,
              let value = try? JSONDecoder().decode(MGSession.self, from: data) else { throw MGError.storage }
        return value
    }
    func delete() throws {
        let s = SecItemDelete(query() as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw MGError.storage }
    }
}

@MainActor final class MGProvider: ObservableObject, SMSProvider, SMSFlowDelegate {
    nonisolated func smsFlow(_ flow: SMSFlow, setChallengeReturn handler: @escaping () -> Void) {
        Task { @MainActor [weak self] in self?.onChallengeReturn = handler }
    }
    enum AccountPhase { case signedOut, signedIn, expired, unavailable }
    @Published private(set) var phase: AccountPhase = .signedOut
    @Published private(set) var session: MGSession?
    @Published private(set) var statusNote = ""
    private let client: MGClient
    private let vault: MGKeychain
    private var challenge: Result<String, MGError>?
    private var challengeTime: Date?
    private let captcha = NECaptcha()
    private weak var presenter: UIViewController?
    private var loading = false
    var onChallengeReturn: (() -> Void)?
    var onSessionChange: ((MGSession?) -> Void)?
    var accountFingerprint: String? { session.map { MGProvider.hash($0.accountToken) } }

    init(client: MGClient = MGClient(), vault: MGKeychain = MGKeychain()) {
        self.client = client; self.vault = vault
        do {
            if let saved = try vault.load() {
                if saved.expired { session = saved; phase = .expired; statusNote = "登录已过期，请重新登录。" }
                else { session = saved; phase = .signedIn }
            }
        } catch { phase = .unavailable; statusNote = "无法读取本机登录信息。" }
    }
    static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }
    func attachPresenter(_ view: UIViewController) { presenter = view }
    func setChallenge(result: Result<String, MGError>, at time: Date = Date()) {
        challenge = result; challengeTime = time
    }
    private func consumeChallenge() -> String? {
        defer { challenge = nil; challengeTime = nil }
        guard let time = challengeTime, Date().timeIntervalSince(time) <= 150,
              let value = challenge, case .success(let token) = value else { return nil }
        return token
    }
    func presentChallenge() async throws {
        guard phase != .unavailable else { throw MGError.storage }
        guard let host = presenter else { throw MGError.captchaFailed }
        let result: Result<String, MGError> = await withCheckedContinuation { continuation in
            captcha.present(from: host) { [weak self] result in
                self?.onChallengeReturn?()
                continuation.resume(returning: result)
            }
        }
        setChallenge(result: result)
        if case .failure(let error) = result { throw error }
    }
    func requestSMS(for mobile: String) async throws {
        guard let validation = consumeChallenge() else { throw MGError.cancelled }
        try await client.sendCode(mobile: mobile, validation: validation)
    }
    func verify(for mobile: String, code: String) async throws {
        guard !loading else { throw MGError.cancelled }
        loading = true; defer { loading = false }
        let new = try await client.login(mobile: mobile, code: code)
        try vault.save(new)
        session = new; phase = .signedIn; statusNote = ""
        onSessionChange?(new)
    }
    func cancel() {
        challenge = nil; challengeTime = nil
    }
    func signOut() {
        challenge = nil; challengeTime = nil
        if (try? vault.delete()) == nil { statusNote = "本机登录信息清理失败，请重试。" }
        session = nil; phase = .signedOut
        onSessionChange?(nil)
    }
    func refreshSession() {
        do {
            let saved = try vault.load()
            guard let saved = saved else { session = nil; phase = .signedOut; onSessionChange?(nil); return }
            if saved.expired {
                if session != saved { onSessionChange?(nil) }
                session = saved; phase = .expired; statusNote = "登录已过期，请重新登录。"
            } else { session = saved; phase = .signedIn }
        } catch { statusNote = "无法读取本机登录信息。"; phase = .unavailable }
    }
    func clear() {
        challenge = nil; challengeTime = nil
        session = nil; phase = .signedOut
        do { try vault.delete() } catch { statusNote = "本机登录信息清理失败，请重试。" }
        onSessionChange?(nil)
    }
}
