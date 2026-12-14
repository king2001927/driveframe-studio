import SwiftUI

struct SMSPage: View {
    @ObservedObject var flow: SMSFlow
    var body: some View {
        Form {
            if !flow.available {
                Section {
                    Label("MG 短信服务未接通",systemImage:"info.circle.fill").foregroundColor(.orange)
                    Text("这是原生界面预览。暂不能发送短信或登录，无需填写手机号。原版登录信息不会自动迁移。")
                        .font(.subheadline).foregroundColor(.secondary)
                }
            }
            if flow.stage == .signedIn {
                Section { Label("已登录",systemImage:"checkmark.circle"); Button("退出登录",role:.destructive) { flow.signOut() } }
            } else {
                Section {
                    TextField("与车辆绑定的手机号",text:Binding(get:{ flow.phone },set: { flow.edit($0) }))
                        .textContentType(.telephoneNumber).keyboardType(.phonePad).disabled(flow.busy)
                    HStack {
                        TextField("短信验证码", text:$flow.code).textContentType(.oneTimeCode).keyboardType(.numberPad)
                            .disabled(flow.stage != .waiting)
                        TimelineView(.periodic(from:.now,by:1)) { _ in
                            Button(flow.remaining > 0 ? "\(flow.remaining) 秒后重发" : "发送验证码") { Task { await flow.send() } }
                                .buttonStyle(.borderless).disabled(!flow.canSend)
                        }
                    }
                } header: { Text("主账号") } footer: { Text("完成易盾人机验证后才会请求发送短信。") }
                .disabled(!flow.available)
                if flow.busy { ProgressView(flow.stage == .humanCheck ? "等待人机验证" : flow.stage == .sending ? "请求发码中" : "正在登录") }
                if !flow.note.isEmpty { Text(flow.note).font(.footnote) }
                Button { Task { await flow.submit() } } label: { Text("登录").frame(maxWidth:.infinity) }
                    .buttonStyle(.borderedProminent).disabled(!flow.canLogin)
            }
        }.navigationTitle("主账号短信登录").navigationBarTitleDisplayMode(.inline)
            .onDisappear { flow.cancelInput() }
    }
}
