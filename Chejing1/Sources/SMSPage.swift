import SwiftUI

struct SMSPage: View {
    @ObservedObject var flow: SMSFlow
    @ObservedObject var provider: MGProvider
    var body: some View {
        Form {
            if !flow.available { Section { Text("账号服务不可用。") } }
            if flow.stage == .signedIn {
                Section {
                    Label(provider.session?.subject ?? "已登录", systemImage: "checkmark.circle")
                    if provider.session?.cars.isEmpty != false { Text("已登录，但未读取到车辆，请稍后在首页刷新。") }
                }
                Section { Button("退出登录", role: .destructive) { flow.signOut() } }
            } else {
                Section {
                    TextField("与车辆绑定的手机号", text: Binding(get: { flow.phone }, set: { flow.edit($0) }))
                        .textContentType(.telephoneNumber).keyboardType(.phonePad).disabled(flow.busy)
                    HStack {
                        TextField("短信验证码", text: $flow.code).textContentType(.oneTimeCode).keyboardType(.numberPad).disabled(flow.stage != .waiting)
                        TimelineView(.periodic(from: .now, by: 1)) { _ in
                            Button(flow.remaining > 0 ? "\(flow.remaining) 秒后重发" : "发送验证码") { Task { await flow.send() } }.buttonStyle(.borderless).disabled(!flow.canSend)
                        }
                    }
                } header: { Text("主账号") } footer: { Text("发送前需完成易盾人机验证。短信是否送达以手机收到为准，此处仅表示请求已提交。") }
                if flow.busy { ProgressView(flow.stage == .humanCheck ? "等待人机验证" : flow.stage == .sending ? "请求发码中" : "正在登录") }
                if !flow.note.isEmpty { Text(flow.note).font(.footnote) }
                Button { Task { await flow.submit() } } label: { Text("登录").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).disabled(!flow.canLogin)
            }
            if !provider.statusNote.isEmpty { Text(provider.statusNote).font(.footnote).foregroundColor(.secondary) }
            SMSHostView(flow: flow, provider: provider).frame(height: 0).accessibilityHidden(true)
        }.navigationTitle("主账号短信登录").navigationBarTitleDisplayMode(.inline)
            .onAppear { provider.refreshSession(); flow.syncStatus() }
            .onDisappear { if flow.stage != .signedIn { flow.cancelInput() } }
    }
}
