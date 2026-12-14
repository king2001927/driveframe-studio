import SwiftUI
import UIKit
import Combine
import CryptoKit

fileprivate typealias KeyData = [String: Any]

fileprivate struct KeyDevice: Identifiable {
    let id: String, name: String, services: String
    let signal: Int?, age: Double
    var title: String { name.isEmpty ? "未命名蓝牙设备" : name }

    init?(_ row: KeyData) {
        guard let id = row["id"] as? String, UUID(uuidString: id) != nil else { return nil }
        self.id = id
        name = (row["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        services = (row["services"] as? [String] ?? []).joined(separator: ", ")
        age = row["ageSeconds"] as? Double ?? 999
        signal = (row["rssi"] as? Int).flatMap(BLEDiscoveryPolicy.signal)
    }
}

// NativeBluetooth 和页面共享主线程；生命周期不依赖页面是否可见。
final class KeyModel: ObservableObject {
    private let ble = NativeBluetooth()
    private var observers = Set<AnyCancellable>()
    private var scope: BLESecurityContext.Scope?
    private var expiry: Date?
    private var showResults = false
    private var suspended = false
    private var phase = "idle"
    private var session = "未登录"
    private var data = KeyData()
    fileprivate private(set) var devices = [KeyDevice]()
    fileprivate private(set) var epoch = UUID()
    @Published fileprivate private(set) var revision: UInt64 = 0

    init() {
        // 冷启动不沿用上次的外设选择；前后台切换保留本次手动连接。
        try? ble.setContext(account: nil, vehicle: nil, expiresAt: nil)
        ble.onEvent = { [weak self] in self?.accept($0) }
        let center = NotificationCenter.default
        center.publisher(for: UIApplication.didEnterBackgroundNotification).sink { [weak self] _ in
            self?.background()
        }.store(in: &observers)
        center.publisher(for: UIApplication.didBecomeActiveNotification).sink { [weak self] _ in
            guard let self = self else { return }
            self.checkExpiry()
            if self.suspended { self.suspended = false; self.ble.resume() }
            self.refresh()
        }.store(in: &observers)
        // 断开回调可能只移除 disconnectingIDs，不再发事件；同时刷新设备年龄。
        Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self = self, !self.suspended else { return }
            self.checkExpiry()
            if self.dropping || !self.devices.isEmpty { self.refresh() }
        }.store(in: &observers)
        if UIApplication.shared.applicationState == .background { background() }
        refresh()
    }

    private func background() {
        suspended = true
        epoch = UUID()
        ble.suspend()
        LogStore.shared.record(.bluetooth, .detail, "进入后台，停止蓝牙扫描")
    }

    func update(account: String, vin: String, expiry: Date) {
        precondition(Thread.isMainThread)
        let a = account.trimmingCharacters(in: .whitespacesAndNewlines)
        let v = vin.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !a.isEmpty, !v.isEmpty, expiry.timeIntervalSince1970.isFinite else {
            reset("账号或车辆信息不完整"); return
        }
        guard expiry > Date() else { reset("会话已过期"); return }
        func hash(_ s: String) -> String {
            SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
        }
        do {
            let next = try BLESecurityContext.Scope(account: hash(a), vehicle: hash(v))
            if next != scope { epoch = UUID(); showResults = false }
            try ble.setContext(account: next.accountFingerprint, vehicle: next.vehicleFingerprint, expiresAt: expiry)
            scope = next
            self.expiry = expiry
            session = "已登录"
            refresh()
            LogStore.shared.record(.bluetooth, .detail, "已同步账号与车辆上下文")
        } catch {
            reset("同步失败，请重新登录")
        }
    }

    func clear() {
        precondition(Thread.isMainThread)
        reset("未登录")
    }

    private func reset(_ message: String) {
        epoch = UUID()
        scope = nil
        expiry = nil
        showResults = false
        session = message
        ble.stopScan()
        ble.disconnect()
        try? ble.setContext(account: nil, vehicle: nil, expiresAt: nil)
        refresh()
        if message == "未登录" {
            LogStore.shared.record(.bluetooth, .detail, "无有效车辆会话，已清理蓝牙状态", code:"BLE_CONTEXT_CLEAR")
        } else {
            LogStore.shared.record(.bluetooth, .error, "会话无效，已清理蓝牙状态")
        }
    }

    private func checkExpiry() {
        if let end = expiry, end <= Date() || !flag("contextBound") { reset("会话已过期") }
    }

    fileprivate func refresh() { accept(ble.snapshot()) }
    private func accept(_ value: KeyData) {
        guard let rev = value["revision"] as? UInt64, rev > revision else { return }
        let old = phase, failed = text("failureCode")
        if selected != value["selectedDeviceID"] as? String { epoch = UUID() }
        data = value
        // 原模块恢复已建立的传输时可能仍报告 backgroundConnected。
        if text("state") != "backgroundConnected" || !["pairing", "transportReady"].contains(old) {
            phase = text("state")
        }
        if failed != text("failureCode"), !text("failureCode").isEmpty {
            switch text("failureCode") {
            case "bluetoothPermission": LogStore.shared.record(.bluetooth,.error,"蓝牙权限未开启",code:"BLE_PERMISSION")
            case "bluetoothUnavailable": LogStore.shared.record(.bluetooth,.error,"系统蓝牙不可用",code:"BLE_UNAVAILABLE")
            case "bluetoothWaitTimeout": LogStore.shared.record(.bluetooth,.error,"等待蓝牙超时",code:"BLE_WAIT_TIMEOUT")
            case "connectionTimeout": LogStore.shared.record(.bluetooth,.error,"设备连接超时",code:"BLE_CONNECT_TIMEOUT")
            case "connectionFailed": LogStore.shared.record(.bluetooth,.error,"设备连接失败",code:"BLE_CONNECT_FAILED")
            case "serviceTimeout": LogStore.shared.record(.bluetooth,.error,"设备服务检查超时",code:"BLE_SERVICE_TIMEOUT")
            case "peerDisconnected": LogStore.shared.record(.bluetooth,.error,"设备异常断开",code:"BLE_DISCONNECT")
            default: LogStore.shared.record(.bluetooth,.error,"蓝牙操作异常",code:"BLE_OTHER")
            }
        } else if old != phase {
            LogStore.shared.record(.bluetooth, .detail, "蓝牙连接状态已变化")
        }
        let rows = showResults ? (value["devices"] as? [KeyData] ?? []) : []
        let next = rows.prefix(80).compactMap(KeyDevice.init)
        // 首次按原生信号顺序，后续保留行位置，避免信号波动时误触。
        var byID = Dictionary(uniqueKeysWithValues: next.map { ($0.id, $0) })
        let retained = devices.compactMap { byID.removeValue(forKey: $0.id) }
        devices = retained + next.filter { byID[$0.id] != nil }
        revision = rev
    }

    private func text(_ key: String) -> String { data[key] as? String ?? "" }
    private func flag(_ key: String) -> Bool { data[key] as? Bool == true }
    fileprivate var selected: String? { data["selectedDeviceID"] as? String }
    fileprivate var closing: [String] { data["disconnectingIDs"] as? [String] ?? [] }
    fileprivate var dropping: Bool { !closing.isEmpty || phase == "disconnecting" }
    fileprivate var scanning: Bool { flag("scanning") || flag("scanRequested") }
    fileprivate var bound: Bool { flag("contextBound") && (expiry ?? .distantPast) > Date() }
    fileprivate var allowed: Bool { !suspended && !dropping && !scanning && selected == nil && !denied && text("radio") != "unsupported" }
    fileprivate var canPrepare: Bool {
        !suspended && !dropping && bound && flag("linkConnected") && flag("compatibleGATT") && phase == "linked"
    }
    fileprivate var denied: Bool {
        ["restricted", "denied"].contains(text("permission")) || text("radio") == "unauthorized"
    }
    fileprivate var summary: String {
        let radio = ["on":"已开启", "off":"已关闭", "unsupported":"不支持", "unauthorized":"受限", "resetting":"重置中"][text("radio")] ?? "待确认"
        let permission = denied ? "未授权" : text("permission") == "allowed" ? "已授权" : "待确认"
        return "\(session) · 蓝牙\(radio) · 权限\(permission)"
    }
    fileprivate var status: String {
        if dropping { return "断开中" }
        if denied { return "需要蓝牙权限" }
        if suspended { return flag("backgroundConnected") ? "后台保持连接" : "已暂停" }
        if flag("scanning") { return "扫描中 · \(Int(ceil(data["scanRemaining"] as? Double ?? 0))) 秒" }
        if scanning { return "等待蓝牙开启或授权" }
        if text("radio") == "off" { return "蓝牙已关闭" }
        if text("radio") == "unsupported" { return "蓝牙不可用" }
        return ["connecting":"正在连接", "discovering":"检测车辆服务", "linked":"蓝牙已连接",
                "pairing":"正在准备传输", "transportReady":"传输已就绪", "transportFailed":"传输失败",
                "failed":"连接失败", "connectionTimeout":"连接超时", "accountExpired":"会话已过期"][phase] ?? "未连接"
    }
    fileprivate var note: String {
        if denied { return "请在系统设置中允许车镜使用蓝牙。" }
        if !bound { return "可以扫描附近设备。本预览版尚未接通在线授权，暂不能连接。" }
        if text("state") == "backgroundConnected" { return "已返回前台，请核对连接状态。" }
        if !showResults && selected == nil { return "请靠近设备，手动开始扫描。" }
        return text("message")
    }
    fileprivate func scan() {
        if scanning { ble.stopScan(); return }
        guard allowed else { return }
        showResults = true
        epoch = UUID()
        LogStore.shared.record(.bluetooth, .normal, "手动扫描附近设备")
        ble.startScan()
    }
    fileprivate func disconnect() {
        LogStore.shared.record(.bluetooth, .normal, "手动断开蓝牙")
        ble.disconnect()
    }
    fileprivate func confirm(_ id: String?, token: UUID) {
        checkExpiry()
        guard token == epoch, bound, !suspended, !dropping else { return }
        if let id = id, selected == nil, devices.contains(where: { $0.id == id }) {
            LogStore.shared.record(.bluetooth, .normal, "手动连接所选设备")
            ble.connect(id: id)
        } else if id == nil && canPrepare {
            LogStore.shared.record(.bluetooth, .normal, "手动准备协议传输")
            ble.prepareTransport()
        }
    }
}

struct KeyPage: View {
    @EnvironmentObject private var model: KeyModel
    @State private var query = ""
    @State private var named = false
    @State private var pending: Request?
    private struct Request: Identifiable {
        let id: UUID
        let device: KeyDevice?
    }
    private var filtered: [KeyDevice] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return model.devices.filter { d in
            (!named || !d.name.isEmpty) && (q.isEmpty || [d.name,d.id,d.services].contains { $0.localizedCaseInsensitiveContains(q) })
        }
    }
    var body: some View {
        let rows = filtered
        return ScrollView {
            VStack(alignment:.leading,spacing:14) {
            CJHeader()
            Text("DIGITAL KEY").font(.caption.bold()).tracking(2).foregroundColor(CJ.blue)
            CJHeading("蓝牙钥匙", "近车与离车设置")
            VStack(alignment:.leading, spacing:14) {
                CJTitle("key", "原生蓝牙", model.status)

                VStack(alignment: .leading, spacing: 6) {
                    Text(model.summary).font(.footnote)
                    Text(model.note).font(.subheadline).foregroundColor(.secondary)
                }
                if model.denied, let url = URL(string: UIApplication.openSettingsURLString) {
                    Link("前往系统设置", destination: url)
                }
                Group { actions }.buttonStyle(.borderedProminent)
                Divider()
                Text("钥匙未认证 · 不支持开锁或自动控制。进入后台停止扫描，已连接设备由系统管理。").font(.caption).foregroundColor(CJ.muted)
            }.cjCard()
            VStack(alignment:.leading,spacing:14) {
                CJTitle("antenna.radiowaves.left.and.right", "附近设备", "共 \(rows.count) 台")
                TextField("搜索设备名称或服务", text: $query).disableAutocorrection(true).padding(12).background(CJ.bg,in:RoundedRectangle(cornerRadius:12))
                Toggle("只显示有名称的设备", isOn: $named)
                if rows.isEmpty { Text(model.scanning ? "正在查找设备…" : "暂无匹配设备").foregroundColor(.secondary) }
                ForEach(rows) { d in
                    Button { pending = Request(id: model.epoch, device: d) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(d.title).lineLimit(1)
                                Text(String(d.id.prefix(8))).font(.caption.monospaced()).foregroundColor(.secondary)
                            }
                            Spacer()
                            Text(d.signal.map { "\($0) dBm" } ?? "—").font(.footnote.monospacedDigit())
                        }
                    }.disabled(!model.bound || model.selected != nil || model.dropping || d.age > 15)
                }
            }.cjCard()
            VStack(alignment:.leading,spacing:10) {
                Link("在 MGControl 中打开蓝牙页面", destination: URL(string: "mgcontrol://bluetooth")!)
                Text("需要另行安装兼容版本。仅跳转页面，不传递账号或车况。").font(.caption).foregroundColor(CJ.muted)
            }.cjCard()
            }.padding(16).frame(maxWidth:640).frame(maxWidth:.infinity)
        }.background(CJ.bg.ignoresSafeArea()).navigationBarHidden(true)
        .alert(item: $pending) { item in
            Alert(title: Text(item.device?.title ?? "准备传输"), message: Text("请确认这是你的设备。此操作不执行控车。"), primaryButton: .default(Text("继续")) { model.confirm(item.device?.id, token: item.id) }, secondaryButton: .cancel(Text("取消")))
        }
    }
    @ViewBuilder private var actions: some View {
        if model.selected == nil {
            Button(model.scanning ? "停止扫描" : "扫描附近设备") { model.scan() }.disabled(!model.scanning && !model.allowed)
        } else {
            if model.canPrepare { Button("准备传输") { pending = Request(id: model.epoch, device: nil) } }
            Button("断开连接", role: .destructive) { model.disconnect() }.disabled(model.dropping)
        }
    }
}
