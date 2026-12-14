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
            case .month: return Date().addingTimeInterval(-2592000)
            case .week: return Date().addingTimeInterval(-604800)
            }
        }
    }
    private struct Payload: Identifiable {
        let id = UUID()
        let text: String
    }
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

    private func reload() {
        entries = store.entries()
        mode = store.mode
        available = store.storageOK
    }
    private func inform(_ message: String) {
        notice = message
        showingNotice = true
    }
    private var results: [LogStore.Entry] {
        var selection = filter
        selection.since = period.since
        return selection.apply(to: entries)
    }

    var body: some View {
        let rows = results
        return List {
            Section {
                Picker("记录模式", selection: $mode) {
                    ForEach(LogStore.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: mode) { value in
                    if value != store.mode && !store.setMode(value) {
                        mode = store.mode
                        inform("记录模式保存失败")
                    }
                }
                if !available {
                    Label("本机存储异常，日志可能不完整", systemImage: "exclamationmark.triangle")
                        .foregroundColor(.orange)
                }
            } header: {
                Text("记录模式 · 已存 \(entries.count) / \(LogStore.capacity) 条")
            } footer: {
                Text("仅在本机记录固定事件。标准模式记录错误和常规事件，切换模式只影响新日志。")
            }
            selectors
            Section {
                if rows.isEmpty {
                    Text(entries.isEmpty ? "暂无日志" : "没有符合条件的日志").foregroundColor(.secondary)
                }
                ForEach(rows) { row in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(row.category.rawValue).fontWeight(.medium)
                            Text(row.level.rawValue).foregroundColor(row.level == .error ? .red : .secondary)
                            Spacer()
                            Text(row.date, format: .dateTime.month().day().hour().minute().second())
                                .monospacedDigit().foregroundColor(.secondary)
                        }.font(.caption)
                        Text(row.message).font(.subheadline)
                    }.padding(.vertical, 3)
                }
            } header: { Text("筛选结果 · \(rows.count) 条 · 最新在前") }
        }
        .navigationTitle("日志中心")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filter.keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索事件、分类或级别")
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Menu {
                    Button {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": LogStore.exportText(rows)]],
                            options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                        inform("已复制 \(rows.count) 条，5 分钟后剪贴板内容过期")
                    } label: { Label("复制筛选结果", systemImage: "doc.on.doc") }
                    .disabled(rows.isEmpty)
                    Button { payload = Payload(text: LogStore.exportText(rows)) } label: {
                        Label("分享筛选结果", systemImage: "square.and.arrow.up")
                    }.disabled(rows.isEmpty)
                    Divider()
                    Button(role: .destructive) { confirming = true } label: {
                        Label("清空全部日志", systemImage: "trash")
                    }.disabled(entries.isEmpty)
                } label: { Label("日志操作", systemImage: "ellipsis.circle") }
                .confirmationDialog("确定清空全部本机日志？", isPresented: $confirming, titleVisibility: .visible) {
                    Button("清空全部", role: .destructive) {
                        if store.clear() { reload() } else { inform("清空失败") }
                    }
                    Button("取消", role: .cancel) {}
                } message: { Text("包括未匹配筛选条件的日志，删除后无法恢复。") }
            }
        }
        .sheet(item: $payload) { LogShare(text: $0.text) }
        .alert(notice, isPresented: $showingNotice) { Button("好", role: .cancel) {} }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: LogStore.changed)
            .throttle(for: .milliseconds(350), scheduler: RunLoop.main, latest: true)) { _ in reload() }
        .onReceive(Timer.publish(every: 60, on: .main, in: .common).autoconnect()) { _ in
            if period != .all { reload() }
        }
    }

    private var selectors: some View {
        Section {
            Picker("时间", selection: $period) {
                ForEach(Period.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.menu)
            Picker("分类", selection: $filter.category) {
                Text("全部分类").tag(LogStore.Category?.none)
                ForEach(LogStore.Category.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }.pickerStyle(.menu)
            Picker("级别", selection: $filter.level) {
                Text("全部级别").tag(LogStore.Level?.none)
                ForEach(LogStore.Level.allCases, id: \.self) { Text($0.rawValue).tag(Optional($0)) }
            }.pickerStyle(.menu)
        } header: {
            HStack {
                Text("筛选")
                Spacer()
                Button("重置") { filter = LogStore.Filter(); period = .all }
            }
        }
    }
}

private struct LogShare: UIViewControllerRepresentable {
    let text: String
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [text], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
