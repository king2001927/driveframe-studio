import Foundation
@MainActor final class Fixture: SMSProvider {
    var fail = 0, sent = 0
    var onSend: (() -> Void)?
    var onChallenge: (() -> Void)?
    var cancelled = 0
    func presentChallenge() async throws {
        onChallenge?()
        if fail == 1 { throw URLError(.timedOut) }
        if fail == 4 { throw CancellationError() }
    }
    func requestSMS(for mobile:String) async throws {
        if fail == 2 { throw URLError(.notConnectedToInternet) }; sent += 1; onSend?()
    }
    func verify(for mobile:String, code:String) async throws { if fail == 3 { throw CancellationError() } }
    func cancel() { cancelled += 1 }
    func signOut() {}
}
@main struct SMSChecks {
    @MainActor static func main() async {
        let log = LogStore(path:":memory:")
        let disabled = SMSFlow(log:log)
        disabled.edit("13000000000"); await disabled.send()
        precondition(!disabled.canSend && disabled.stage == .idle && disabled.note.isEmpty)
        precondition(disabled.phone.isEmpty && disabled.accountLabel == "未接入")
        var clock = 100.0
        let p = Fixture(), phone = "+86 130 0000 0000"
        let f = SMSFlow(provider:p,log:log,now:{clock})
        f.edit("1");precondition(!f.canSend)
        f.edit(phone);precondition(f.canSend)
        for i in 1...2 { p.fail = i; await f.send();precondition(f.remaining == 0 && f.stage == .idle && p.sent == 0) }
        p.fail = 4; await f.send()
        precondition(f.stage == .idle && f.note == "操作已取消。" && p.sent == 0)
        p.onChallenge = { [weak f] in f?.leavePage() }
        p.fail = 0; await f.send(); await f.send();precondition(f.remaining == 60 && p.sent == 1)
        f.updateCode("202020"); f.leavePage(); clock += 12
        precondition(f.code.isEmpty && f.remaining == 48 && f.stage == .waiting && p.cancelled == 0)
        f.updateCode("abcde"); precondition(!f.canLogin)
        f.updateCode("123"); precondition(!f.canLogin)
        f.updateCode("1234"); precondition(f.canLogin)
        f.updateCode("12345678"); precondition(f.canLogin)
        f.updateCode("123456789"); precondition(!f.canLogin && f.code.isEmpty)
        f.updateCode("202020"); f.edit("13900000000");precondition(f.code.isEmpty && !f.canLogin && !f.canSend)
        clock += 60;await f.send();f.updateCode("202020");precondition(f.canLogin)
        p.fail = 3; await f.submit();precondition(f.stage == .waiting && f.code.isEmpty)
        p.fail = 0; f.updateCode("202020");await f.submit();precondition(f.stage == .signedIn && f.phone.isEmpty)
        f.leavePage(); precondition(f.accountLabel == "已登录")
        f.signOut();clock += 61;f.edit(phone);p.onSend = { f.cancelInput() };await f.send();precondition(f.stage == .idle && f.note.isEmpty && p.sent == 3)
        precondition(p.cancelled == 1 && f.accountLabel == "未登录")
        p.onSend = nil; p.onChallenge = { [weak f] in f?.cancelInput() }
        f.edit(phone); await f.send(); precondition(p.sent == 3 && p.cancelled == 2 && f.stage == .idle)
        print("PASS offline: presentation, navigation, cooldown retention, status, cancellation, late callbacks")
        let text = LogStore.exportText(log.entries());precondition(!text.contains("202020") && !text.contains("000000"))
        print("PASS offline: unavailable, challenge, delivery, cooldown, number change, rejection, success, signout, cancellation, privacy")
    }
}
