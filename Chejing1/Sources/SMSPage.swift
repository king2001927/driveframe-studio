import SwiftUI

@MainActor struct SMSCard: View {
    @ObservedObject var flow: SMSFlow
    @ObservedObject private var gateway = MGAuthChallengeGateway.shared
    @State private var editing = false
    @State private var endpoint = MGAuthConfigStore.load()?.endpoint ?? "https://mp.ebanma.com"
    @State private var signingKey = ""
    @State private var captchaID = MGAuthConfigStore.load()?.captchaID ?? ""
    @State private var configNote = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            CJTitle("lock.fill", "主账号短信登录", "登录或更新主账号凭证")
                .padding(.bottom, 8)
            ConfigEditor(endpoint:$endpoint, signingKey:$signingKey, captchaID:$captchaID,
                         editing:$editing, note:configNote, save:saveConfig)
            if flow.stage == .signedIn {
                Label("已通过 MG 账号登录", systemImage:"checkmark.circle.fill").font(.headline).foregroundColor(CJ.blue)
                Button(role:.destructive) { flow.signOut() } label: {
                    Label("退出登录", systemImage:"rectangle.portrait.and.arrow.right").frame(maxWidth:.infinity,minHeight:44)
                }.buttonStyle(.bordered)
            } else {
                Text("主账号手机号").font(.caption.bold()).foregroundColor(CJ.muted)
                TextField("输入与车机绑定的手机号", text:Binding(get:{flow.phone},set:{flow.edit($0)}))
                    .textContentType(.telephoneNumber).keyboardType(.phonePad).disabled(flow.busy || !flow.available)
                    .padding(12).background(CJ.soft,in:RoundedRectangle(cornerRadius:12))
                if flow.nextSend > 0 && flow.available {
                    TimelineView(.periodic(from:.now,by:1)) { _ in sendButton }
                } else { sendButton }
                Text(flow.available ? "点击发送后会自动弹出人机验证，滑动通过即发送短信。" : "尚未接入短信服务，保存配置后可发码和登录。")
                    .font(.caption).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
                if !flow.available {
                    Label("请先配置登录服务提供的地址、签名密钥和验证 ID。", systemImage:"exclamationmark.triangle")
                        .font(.caption).foregroundColor(.orange).fixedSize(horizontal:false,vertical:true)
                }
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
                    Label(flow.note, systemImage:"info.circle").font(.footnote)
                        .foregroundColor(flow.stage == .waiting ? CJ.blue : .orange)
                        .fixedSize(horizontal:false,vertical:true)
                }
                Button { Task { await flow.submit() } } label: {
                    Text("登录并连接").fontWeight(.semibold).frame(maxWidth:.infinity,minHeight:46)
                }.buttonStyle(.borderedProminent).disabled(!flow.canLogin)
            }
            Text("手机号、验证码、令牌和签名密钥不会写入诊断日志。")
                .font(.caption).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
        }.cjCard().tint(CJ.blue)
        .onDisappear { flow.leavePage() }
        .sheet(item: $gateway.request, onDismiss: { gateway.resolve(.failure(MGAuthError.cancelled)) }) { request in
            MGAuthChallengeSheet(captchaID: request.captchaID) { result in gateway.resolve(result) }
        }
    }

    private func saveConfig() {
        let key = signingKey.replacingOccurrences(of:"\n", with:"").replacingOccurrences(of:"\r", with:"")
        let captcha = captchaID.trimmingCharacters(in:.whitespacesAndNewlines)
        guard let normalized = MGAuthConfig.normalize(endpoint), !key.isEmpty, !captcha.isEmpty else {
            configNote = "请完整填写有效的 HTTPS 服务地址、签名密钥和验证 ID。"
            return
        }
        let config = MGAuthConfig(endpoint: normalized, signingKey: key, captchaID: captcha)
        guard MGAuthConfigStore.save(config) else {
            configNote = "配置未能写入本机安全存储，请重试。"
            return
        }
        configNote = ""
        signingKey = ""
        editing = false
        flow.reloadProvider()
        LogStore.shared.record(.login, .normal, "登录服务配置已更新", code:"AUTH_CONFIG_READY")
    }

    private struct ConfigEditor: View {
        @Binding var endpoint: String
        @Binding var signingKey: String
        @Binding var captchaID: String
        @Binding var editing: Bool
        let note: String
        let save: () -> Void
        var body: some View {
            if !editing {
                Button { editing = true } label: {
                    Label(MGAuthConfigStore.load() == nil ? "配置短信登录服务" : "更新短信登录配置", systemImage:"gearshape")
                        .frame(maxWidth:.infinity,minHeight:36)
                }.buttonStyle(.bordered)
            } else {
                VStack(alignment:.leading,spacing:10) {
                    labeled("服务地址", placeholder:"https://mp.ebanma.com", value:$endpoint)
                    secret("签名密钥", value:$signingKey)
                    labeled("验证 ID", placeholder:"登录服务提供的验证 ID", value:$captchaID)
                    Text("签名配置只保存在本机，不会写入源码、日志或分享文件。")
                        .font(.caption2).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
                    if !note.isEmpty {
                        Text(note).font(.caption).foregroundColor(.orange).fixedSize(horizontal:false,vertical:true)
                    }
                    HStack {
                        Button("取消") { editing = false }.buttonStyle(.bordered)
                        Spacer()
                        Button("保存配置", action: save).buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        private func labeled(_ title: String, placeholder: String, value: Binding<String>) -> some View {
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.caption2.bold()).foregroundColor(CJ.muted)
                TextField(placeholder, text:value).textInputAutocapitalization(.never)
                    .autocorrectionDisabled().keyboardType(.URL)
            }
        }
        private func secret(_ title: String, value: Binding<String>) -> some View {
            VStack(alignment:.leading,spacing:4) {
                Text(title).font(.caption2.bold()).foregroundColor(CJ.muted)
                SecureField("必填，仅保存在本机", text:value).textContentType(.oneTimeCode)
            }
        }
    }

    private var sendButton: some View {
        Button { Task { await flow.send() } } label: {
            HStack { Spacer(); Text(flow.remaining > 0 ? "\(flow.remaining) 秒后重发" : "发送验证码").monospacedDigit(); Spacer() }
                .frame(minHeight:44)
        }.buttonStyle(.borderedProminent).disabled(!flow.canSend)
    }
}
