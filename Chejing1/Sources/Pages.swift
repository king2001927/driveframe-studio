import SwiftUI
import MapKit
import UIKit

struct Details: View {
    @EnvironmentObject var garage: Garage
    var snapshot: VehicleSnapshot? = nil
    var car: VehicleSnapshot? { snapshot ?? garage.latest }
    let wheels = ["左前","右前","左后","右后"]
    let doors = ["左前门","右前门","左后门","右后门","引擎盖","后备箱","左前窗","右前窗","左后窗","右后窗","天窗"]
    var body: some View {
        List {
            Section("本机记录 · 非实时") {
                ValueRow("剩余油量",metric(car?.fuel,"%",1))
                ValueRow("剩余续航",metric(car?.range," km"))
                ValueRow("总里程",metric(car?.mileage," km",1))
                ValueRow("车内温度",metric(car?.temperature,"°C",1))
                ValueRow("空调",car?.ac.map { $0 ? "已开启" : "已关闭" } ?? "—")
                ValueRow("中央门锁",car?.locked.map { $0 ? "已锁止" : "未锁止" } ?? "—")
            }
            Section("轮胎压力") {
                ForEach(0..<4) { i in ValueRow(wheels[i], metric(car?.tires[i]," bar",2)) }
            }
            Section("门窗与舱盖") {
                ForEach(doors,id:\.self) { name in
                    let open = car?.openings[name]
                    HStack { Text(name); Spacer(); Text(open.map { $0 ? "已打开" : "已关闭" } ?? "—").foregroundColor(open == true ? .orange : .secondary) }
                }
            }
        }.navigationTitle("车况详情").navigationBarTitleDisplayMode(.inline)
    }
}

struct EntryForm: View {
    @EnvironmentObject var garage: Garage
    @Environment(\.dismiss) var dismiss
    @State var km = ""
    @State var fuel = ""
    @State var distance = ""
    private var item: VehicleSnapshot? {
        guard let m = Double(km), (0...9999999).contains(m), let pct = Double(fuel), (0...100).contains(pct) else { return nil }
        var values = ["fuelPct":pct, "odometerKm":m]
        if !distance.isEmpty {
            guard let r = Double(distance), (0...5000).contains(r) else { return nil }
            values["rangeKm"] = r
        }
        return VehicleSnapshot(json:values)
    }
    var body: some View {
        Form {
            Section("MG7 · 仪表读数") {
                TextField("总里程（km）",text:$km)
                TextField("剩余油量（0–100%）",text:$fuel)
                TextField("剩余续航（km，选填）",text:$distance)
            }.keyboardType(.decimalPad)
            Section { Button("保存本次记录") { if let car = item { garage.append(car); dismiss() } }.disabled(item == nil) }
            Text("首页会显示最新记录。未填写的车况保持未知，不沿用上次状态。")
        }.navigationTitle("手动记录").navigationBarTitleDisplayMode(.inline)
    }
}

struct Records: View {
    @EnvironmentObject var garage: Garage
    @State private var confirm = false
    var body: some View {
        List {
            NavigationLink("手动记录") { EntryForm() }
            ImportButton()
            Section("最近 60 条 · 按录入时间排列") {
                ForEach(Array(garage.history.reversed()),id:\.date) { car in
                    NavigationLink(destination:Details(snapshot:car)) {
                        VStack(alignment:.leading) {
                            Text("\(metric(car.mileage," km")) · \(metric(car.fuel,"%"))")
                            Text(car.date.formatted()).font(.caption).foregroundColor(.secondary)
                        }
                    }
                }
            }
            if !garage.history.isEmpty {
                Button("清空车况记录",role:.destructive) { confirm = true }
                    .confirmationDialog("此操作不可撤销",isPresented:$confirm,titleVisibility:.visible) {
                        Button("全部清空",role:.destructive) { garage.clear() }
                    }
            }
        }.navigationTitle("车况记录").navigationBarTitleDisplayMode(.inline)
    }
}

struct Energy: View {
    @EnvironmentObject var garage: Garage
    @AppStorage("tank") private var tank = ""
    var body: some View {
        List {
            Section("请按实际配置填写") { TextField("油箱容积（L）",text:$tank).keyboardType(.decimalPad) }
            Section("相邻记录 · 估算油耗") {
                if garage.history.count < 2 { Text("请先记录两次总里程和剩余油量。") }
                ForEach(Array(garage.history.indices.dropFirst().reversed()),id:\.self) { i in
                    if i < garage.history.count {
                        let car = garage.history[i]
                        let result = car.consumption(since:garage.history[i-1],capacity:Double(tank) ?? 0)
                        ValueRow(metric(car.mileage," km"),metric(result," L/100 km",2))
                    }
                }
            }
            Text("按油量百分比变化和油箱容积估算。行驶不超过 5 km、油量上升或数据不全时不计算。请勿混用不同车辆的记录。 ").font(.footnote).foregroundColor(.secondary)
            NavigationLink("车况记录") { Records() }
        }.navigationTitle("能耗分析").navigationBarTitleDisplayMode(.inline)
    }
}

struct PositionPage: View {
    @EnvironmentObject var garage: Garage
    var body: some View {
        VStack(spacing:18) {
            if let car = garage.latest, let lat = car.latitude, let lon = car.longitude {
                SnapshotMap(point: CLLocationCoordinate2D(latitude:lat, longitude:lon)).id(car.date)
                Text("导入快照位置 · 非实时，坐标系可能存在偏差").font(.footnote).foregroundColor(.secondary)
            } else {
                Spacer()
                Image(systemName:"map.fill").font(.system(size:48)).foregroundColor(.blue)
                Text("暂无车辆位置").font(.title2.bold())
                Text("仅显示最新导入车况中已获授权的位置，退出应用后不保存坐标。不会使用手机位置代替车辆位置。 ").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                ImportButton().buttonStyle(.borderedProminent)
                Spacer()
            }
        }.padding().navigationTitle("车辆位置")
    }
}
struct SnapshotMap: View {
    struct Pin: Identifiable { let id = 1; let point: CLLocationCoordinate2D }
    @State var region: MKCoordinateRegion
    let pin: Pin
    init(point: CLLocationCoordinate2D) {
        pin = Pin(point:point)
        _region = State(initialValue: MKCoordinateRegion(center:point,latitudinalMeters:1000,longitudinalMeters:1000))
    }
    var body: some View {
        Map(coordinateRegion:$region, annotationItems:[pin]) { p in MapMarker(coordinate:p.point,tint:.blue) }.clipShape(RoundedRectangle(cornerRadius:24))
    }
}
@MainActor struct Profile: View {
    @EnvironmentObject private var provider: MGProvider
    @AppStorage("theme") var theme = "system"
    var body: some View {
        Form {
            Section {
                Label("名爵 MG7 · 燃油版", systemImage:"car.fill")
                NavigationLink(destination: SMSGateway()) {
                    Label("主账号短信登录", systemImage:"message.fill")
                    Spacer()
                    Text(provider.phase == .signedIn ? "已登录" : provider.phase == .expired ? "已过期" : "未登录").font(.caption).foregroundColor(.secondary)
                }
            } footer: { Text("仅保存本机登录会话；尚未接通车况同步与车控。") }
            Section {
                NavigationLink(destination:Records()) { Label("车况记录",systemImage:"clock.fill") }
                NavigationLink(destination:Energy()) { Label("能耗分析",systemImage:"chart.bar.fill") }
                NavigationLink(destination:LogCenter()) { Label("日志中心",systemImage:"doc.text.fill") }
            }
            Section("外观") {
                Picker("外观", selection:$theme) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                }.pickerStyle(.segmented)
            }
            ValueRow("车镜","1.0.2 (102) · 原生短信登录")
        }.navigationTitle("我的").onAppear { provider.refreshSession() }
    }
}

@MainActor struct SMSGateway: View {
    @EnvironmentObject private var provider: MGProvider
    @State private var flow: SMSFlow?
    var body: some View {
        Group {
            if let flow = flow { SMSPage(flow: flow, provider: provider) }
            else { ProgressView().onAppear { flow = SMSFlow(provider: provider) } }
        }
    }
}
struct SMSHostView: UIViewRepresentable {
    let provider: MGProvider
    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        Task { @MainActor in SMSHostView.attach(provider) }
        return view
    }
    func updateUIView(_ view: UIView, context: Context) {
        Task { @MainActor in SMSHostView.attach(provider) }
    }
    @MainActor static func attach(_ provider: MGProvider) {
        func search(_ base: UIViewController?) -> UIViewController? {
            var top = base
            while let next = top?.presentedViewController { top = next }
            if let nav = top as? UINavigationController { return search(nav.visibleViewController ?? nav.topViewController) }
            if let tab = top as? UITabBarController { return search(tab.selectedViewController) }
            return top
        }
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        let host = search(scene?.windows.first(where: \.isKeyWindow)?.rootViewController)
        if let host = host { provider.attachPresenter(host) }
    }
    func makeCoordinator() -> Coordinator { Coordinator(provider: provider) }
    final class Coordinator {
        let provider: MGProvider
        init(provider: MGProvider) { self.provider = provider }
    }
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {}
}
