import SwiftUI

struct SMSPage: View {
    @ObservedObject var flow: SMSFlow
    @State private var preview = false
    @State private var trace = LogStore.Trace()
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                CJHeading("主账号短信登录", "短信验证码登录名爵 MG7 账号")
                VStack(alignment:.leading,spacing:14) {
                    CJTitle("lock.fill", "账号安全", "验证前请确认手机号已绑定车辆主账号")
                    if !flow.available { Label("离线预览，不发送短信，请勿填写个人资料。",systemImage:"exclamationmark.triangle.fill").foregroundColor(.orange) }
                    if flow.stage == .signedIn {
                        Label("已登录",systemImage:"checkmark.circle.fill").font(.headline).foregroundColor(CJ.blue)
                        Button(role:.destructive) { flow.signOut() } label: {
                            Label("退出登录",systemImage:"rectangle.portrait.and.arrow.right").frame(maxWidth:.infinity,minHeight:44)
                        }.buttonStyle(.bordered)
                    } else {
                        Text("手机号").font(.caption.bold()).foregroundColor(CJ.muted)
                        TextField("与车辆绑定的手机号",text:Binding(get:{flow.phone},set:{flow.edit($0)}))
                            .textContentType(.telephoneNumber).keyboardType(.phonePad).disabled(flow.busy || !flow.available)
                            .padding(12).background(CJ.soft,in:RoundedRectangle(cornerRadius:12))
                        TimelineView(.periodic(from:.now,by:1)) { _ in
                        Button { Task { await flow.send() } } label: {
                            HStack { Spacer(); Text(flow.remaining > 0 ? "\(flow.remaining) 秒后重发" : "发送验证码").monospacedDigit(); Spacer() }
                                .frame(minHeight:44)
                        }.buttonStyle(.borderedProminent).disabled(!flow.canSend)
                        }
                        Text("点击发送后，请在弹出的易盾验证窗口完成滑块验证。短信是否送达，以手机实际收到为准。")
                            .font(.caption).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
                        Text("短信验证码").font(.caption.bold()).foregroundColor(CJ.muted).padding(.top,4)
                        TextField("输入短信验证码",text:$flow.code).textContentType(.oneTimeCode)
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
                    if !flow.available {
                        Button("测试弹窗与日志（离线）") {
                            trace = LogStore.Trace()
                            LogStore.shared.record(.login,.normal,"请求显示本机测试弹窗",code:"UI_SHEET_REQUEST",trace:trace)
                            preview = true
                        }.frame(maxWidth:.infinity).buttonStyle(.bordered)
                    }
                }.cjCard()
                VStack(alignment:.leading,spacing:8) {
                    Label("隐私与连接状态",systemImage:"hand.raised.fill").font(.subheadline.bold()).foregroundColor(CJ.blue)
                    Text(flow.available ? "请在本机完成验证。手机号与验证码不会写入诊断日志。" : "此处只检查原生窗口显示和日志记录，不访问登录服务，也不能验证易盾。")
                        .font(.caption).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
                }.cjCard()
            }.padding(16).frame(maxWidth:620).frame(maxWidth:.infinity)
        }
        .background(CJ.bg.ignoresSafeArea()).tint(CJ.blue)
        .navigationBarHidden(false).navigationTitle("主账号短信登录").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented:$preview, onDismiss: {
            LogStore.shared.record(.login,.normal,"本机测试弹窗关闭",code:"UI_SHEET_CLOSED",trace:trace)
        }) {
            VStack(spacing:16) {
                Image(systemName:"checkmark.circle").font(.largeTitle).foregroundColor(CJ.blue)
                Text("原生弹窗已显示").font(.title2.bold())
                Text("这不是易盾验证，未请求短信。请在日志中心查看同一操作编号的记录。").foregroundColor(CJ.muted)
                Button("完成") { preview = false }.buttonStyle(.borderedProminent)
            }.padding().onAppear {
                LogStore.shared.record(.login,.normal,"本机测试弹窗已显示",code:"UI_SHEET_SHOWN",trace:trace)
            }
        }
        .onDisappear { flow.leavePage() }
    }
}
