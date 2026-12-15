import SwiftUI

@MainActor struct SMSCard: View {
    @ObservedObject var flow: SMSFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CJTitle("lock.fill", "主账号短信登录", "登录或更新主账号凭证")
                .padding(.bottom, 8)
            if flow.stage == .signedIn {
                Label("已通过 MG 账号登录",systemImage:"checkmark.circle.fill").font(.headline).foregroundColor(CJ.blue)
                Button(role:.destructive) { flow.signOut() } label: {
                    Label("退出登录",systemImage:"rectangle.portrait.and.arrow.right").frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(.bordered)
            } else {
                Text("主账号手机号").font(.caption.bold()).foregroundColor(CJ.muted)
                TextField("输入与车机绑定的手机号",text:Binding(get:{flow.phone},set:{flow.edit($0)}))
                    .textContentType(.telephoneNumber).keyboardType(.phonePad).disabled(flow.busy || !flow.available)
                    .padding(12).background(CJ.soft,in:RoundedRectangle(cornerRadius:12))
                if flow.nextSend > 0 && flow.available {
                    TimelineView(.periodic(from:.now,by:1)) { _ in sendButton }
                } else { sendButton }
                Text(flow.available ? "点击发送后会自动弹出人机验证，滑动通过即发送短信。" : "当前版本尚未接入短信服务，无法发码或登录。")
                    .font(.caption).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
                Text("验证码").font(.caption.bold()).foregroundColor(CJ.muted).padding(.top,4)
                TextField("输入短信验证码", text: Binding(get: { flow.code }, set: { flow.updateCode($0) })).textContentType(.oneTimeCode)
                    .keyboardType(.numberPad).disabled(flow.stage != .waiting)
                    .padding(12).background(CJ.soft,in:RoundedRectangle(cornerRadius:12))
                if flow.busy {
                    HStack(spacing:9) {
                        ProgressView()
                        Text(flow.stage == .humanCheck ? "正在打开人机验证…" : flow.stage == .sending ? "正在请求发送短信…" : "正在登录…")
                    }.font(.footnote).foregroundColor(CJ.muted)
                }
                if flow.busy || flow.stage == .waiting {
                    Button("取消本次登录") { flow.cancelInput() }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                if !flow.note.isEmpty {
                    Label(flow.note,systemImage:"info.circle").font(.footnote).foregroundColor(flow.stage == .waiting ? CJ.blue : .orange)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Button { Task { await flow.submit() } } label: {
                    Text("登录并连接").fontWeight(.semibold).frame(maxWidth:.infinity,minHeight:46)
                }.buttonStyle(.borderedProminent).disabled(!flow.canLogin)
            }
            Text("手机号和验证码不会写入诊断日志。")
                .font(.caption).foregroundColor(CJ.muted)
        }.cjCard().tint(CJ.blue)
        .onDisappear { flow.leavePage() }
    }

    private var sendButton: some View {
        Button { Task { await flow.send() } } label: {
            HStack { Spacer(); Text(flow.remaining > 0 ? "\(flow.remaining) 秒后重发" : "发送验证码").monospacedDigit(); Spacer() }
                .frame(minHeight:44)
        }.buttonStyle(.borderedProminent).disabled(!flow.canSend)
    }
}
