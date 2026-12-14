import SwiftUI
import UIKit
import Combine

struct LogCenter: View {
    private enum Period: String, CaseIterable {
        case all = "全部时间", hour = "近 1 小时", day = "近 24 小时", week = "近 7 天", month = "近 30 天"
        var since: Date? {
            switch self {
            case .all: return nil
            case .hour: return Date().addingTimeInterval(-3600)
            case .day: return Date().addingTimeInterval(-86400)
            case .week: return Date().addingTimeInterval(-604800)
            case .month: return Date().addingTimeInterval(-2592000)
            }
        }
    }
    private struct Payload: Identifiable { let id = UUID(); let url: URL }
    private let store = LogStore.shared
    @State private var entries: [LogStore.Entry] = []
    @State private var mode = LogStore.Mode.standard
    @State private var filter = LogStore.Filter()
    @State private var period = Period.all
    @State private var available = true
    @State private var confirming = false
    @State private var payload: Payload?
    @State private var notice = ""
    @State private var showingNotice = false
    private var results: [LogStore.Entry] {
        var selection = filter; selection.since = period.since
        return selection.apply(to: entries)
    }
    private func reload() { entries = store.entries(); mode = store.mode; available = store.storageOK }
    private func inform(_ text: String) { notice = text; showingNotice = true }
    @State private var packing = false
    private func shareZip() {
        guard !packing else { return }; packing = true
        let snapshot = results
        Task { @MainActor in
        defer { packing = false }
        do {
            let data = try await Task.detached(priority:.userInitiated) { try LogStore.exportArchive(snapshot) }.value
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("chejing-logs-\(UUID().uuidString).zip")
            try data.write(to: url, options:[.atomic,.completeFileProtection])
            payload = Payload(url:url)
        } catch { inform("无法生成 ZIP 日志包，请检查本机存储空间。") }
        }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment:.leading, spacing:14) {
                CJHeader()
                HStack(alignment:.firstTextBaseline) {
                    CJHeading("日志中心", "结构化诊断 · 仅保存在本机 · 最多 \(LogStore.capacity.formatted()) 条")
                    Spacer(minLength:4); Text("1.0.4").font(.caption).foregroundColor(CJ.muted)
                }
                VStack(alignment:.leading, spacing:12) {
                    Text("记录模式 · 已存 \(entries.count) / \(LogStore.capacity)").font(.headline)
                    Picker("记录模式",selection:$mode) {
                        ForEach(LogStore.Mode.allCases,id:\.self) { Text($0.title).tag($0) }
                    }.pickerStyle(.segmented)
                    Text("仅影响新记录；标准模式保存常规与错误，详细模式增加操作追踪信息。").font(.caption).foregroundColor(CJ.muted)
                    if !available { Label("日志存储异常，部分记录可能缺失",systemImage:"exclamationmark.triangle.fill").font(.caption).foregroundColor(.orange) }
                }.cjCard()
                VStack(alignment:.leading, spacing:12) {
                    HStack { Text("日志筛选").font(.headline); Spacer(); Button("重置") { filter = LogStore.Filter(); period = .all }.foregroundColor(CJ.blue) }
                    HStack(spacing:8) {
                        Image(systemName:"magnifyingglass").foregroundColor(CJ.muted)
                        TextField("搜索事件、事件码、操作编号",text:$filter.keyword)
                            .textInputAutocapitalization(.never).disableAutocorrection(true)
                    }.padding(12).background(CJ.soft,in:RoundedRectangle(cornerRadius:13))
                    HStack(spacing:7) {
                        Picker("分类",selection:$filter.category) {
                            Text("全部分类").tag(LogStore.Category?.none)
                            ForEach(LogStore.Category.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                        }.pickerStyle(.menu).frame(maxWidth:.infinity,alignment:.leading)
                        Picker("级别",selection:$filter.level) {
                            Text("全部级别").tag(LogStore.Level?.none)
                            ForEach(LogStore.Level.allCases,id:\.self) { Text($0.rawValue).tag(Optional($0)) }
                        }.pickerStyle(.menu).frame(maxWidth:.infinity,alignment:.leading)
                        Picker("时间",selection:$period) {
                            ForEach(Period.allCases,id:\.self) { Text($0.rawValue).tag($0) }
                        }.pickerStyle(.menu).frame(maxWidth:.infinity,alignment:.leading)
                    }.tint(CJ.blue).font(.caption)
                    HStack {
                        Text("显示 \(results.count) / \(entries.count) 条").font(.footnote).foregroundColor(CJ.muted)
                        Spacer()
                        Button("清空全部",role:.destructive) { confirming = true }.font(.footnote)
                    }
                    HStack(spacing:9) {
                        Button(action:shareZip) {
                            Label(packing ? "打包中" : "分享 ZIP",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity,minHeight:46)
                        }.buttonStyle(.borderedProminent).disabled(results.isEmpty || packing)
                        Button {
                            UIPasteboard.general.setItems([["public.utf8-plain-text":LogStore.exportText(results)]], options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(300)])
                            inform("已复制 \(results.count) 条筛选结果文本。")
                        } label: {
                            Label("复制文本",systemImage:"doc.on.doc").frame(maxWidth:.infinity,minHeight:46)
                        }.buttonStyle(.bordered).disabled(results.isEmpty || packing)
                    }.tint(CJ.blue)
                    Text("ZIP 内含 logs.txt、events.jsonl、errors.txt 和 summary.json；不含手机号、验证码、令牌或请求正文。")
                        .font(.caption2).foregroundColor(CJ.muted).fixedSize(horizontal:false,vertical:true)
                }.cjCard()
                if results.isEmpty {
                    Text(entries.isEmpty ? "暂无日志" : "没有符合条件的日志").font(.footnote).foregroundColor(CJ.muted).frame(maxWidth:.infinity).cjCard()
                }
                ForEach(results) { row in
                    VStack(alignment:.leading,spacing:9) {
                        HStack(alignment:.firstTextBaseline) {
                            Text("\(row.category.rawValue) · \(row.level.rawValue)").font(.subheadline.bold())
                                .foregroundColor(row.level == .error ? .red : CJ.blue)
                            Spacer(minLength:4)
                            Text(row.date,format:.dateTime.year().month().day().hour().minute().second())
                                .font(.caption.monospacedDigit()).foregroundColor(CJ.muted).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        Text(row.message).font(.body).foregroundColor(CJ.ink).fixedSize(horizontal:false,vertical:true)
                        DisclosureGroup("诊断详情") {
                            VStack(alignment:.leading,spacing:5) {
                                Text("事件码：\(row.info?.code ?? "LEGACY")")
                                Text("源码：\(row.info?.source ?? "旧版日志") · \(row.info?.line.description ?? "—")")
                                Text("函数：\(row.info?.function ?? "无诊断元数据")")
                                if let id = row.info?.trace { Text("操作编号：\(id)") }
                                if let ms = row.info?.elapsedMs { Text("耗时：\(ms) ms") }
                                if let http = row.info?.httpStatus { Text("HTTP：\(http)") }
                            }.font(.caption.monospaced()).foregroundColor(CJ.muted).frame(maxWidth:.infinity,alignment:.leading).padding(.top,6)
                        }.font(.caption).tint(CJ.blue)
                    }.cjCard()
                }
            }.padding(16).frame(maxWidth:680).frame(maxWidth:.infinity)
        }
        .background(CJ.bg.ignoresSafeArea()).tint(CJ.blue)
        .navigationBarHidden(false).navigationBarTitleDisplayMode(.inline)
        .onChange(of:mode) { value in
            if value != store.mode && !store.setMode(value) { mode = store.mode; inform("记录模式保存失败。") }
        }
        .confirmationDialog("确定清空全部本机日志？",isPresented:$confirming,titleVisibility:.visible) {
            Button("清空全部",role:.destructive) { if store.clear() { reload() } else { inform("清空失败。") } }
            Button("取消",role:.cancel) {}
        } message: { Text("包括未匹配筛选条件的日志，删除后无法恢复。") }
        .sheet(item:$payload) { item in LogShare(url:item.url).onDisappear { try? FileManager.default.removeItem(at:item.url) } }
        .alert(notice,isPresented:$showingNotice) { Button("好",role:.cancel) {} }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for:LogStore.changed)
            .throttle(for:.milliseconds(350),scheduler:RunLoop.main,latest:true)) { _ in reload() }
        .onReceive(Timer.publish(every:60,on:.main,in:.common).autoconnect()) { _ in if period != .all { reload() } }
    }
}

private struct LogShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems:[url],applicationActivities:nil)
    }
    func updateUIViewController(_ controller:UIActivityViewController,context:Context) {}
}
