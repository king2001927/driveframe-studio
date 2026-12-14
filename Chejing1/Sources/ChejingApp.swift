import SwiftUI
import UniformTypeIdentifiers

@main struct ChejingApp: App {
    @State private var tab = 0
    @AppStorage("theme") var theme = "system"
    @StateObject private var garage = Garage()
    var body: some Scene {
        WindowGroup {
            ZStack {
                NavigationView { Dashboard() }.opacity(tab == 0 ? 1:0).allowsHitTesting(tab == 0).accessibilityHidden(tab != 0)
                NavigationView { KeyHost() }.opacity(tab == 1 ? 1:0).allowsHitTesting(tab == 1).accessibilityHidden(tab != 1)
                NavigationView { PositionPage() }.opacity(tab == 2 ? 1:0).allowsHitTesting(tab == 2).accessibilityHidden(tab != 2)
                NavigationView { Profile() }.opacity(tab == 3 ? 1:0).allowsHitTesting(tab == 3).accessibilityHidden(tab != 3)
            }.safeAreaInset(edge:.bottom, spacing:0) { CJDock(tab:$tab) }.navigationViewStyle(.stack).environmentObject(garage)
                .preferredColorScheme(theme == "system" ? nil : (theme == "light" ? .light : .dark))
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .onAppear { LogStore.shared.record(.app, .normal, "原生应用启动") }
        }
    }
}

struct KeyHost: View {
    @StateObject private var keys = KeyModel()
    var body: some View { KeyPage().environmentObject(keys) }
}

final class Garage: ObservableObject {
    @Published private(set) var history: [VehicleSnapshot] = []
    var latest: VehicleSnapshot? { history.last }
    private static let key = "chejing.fuel.history"
    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let old = try? JSONDecoder().decode([VehicleSnapshot].self, from: data) { history = old }
    }
    func append(_ item: VehicleSnapshot) {
        history = Array((history + [item]).suffix(60))
        var sanitized = history
        for i in sanitized.indices { sanitized[i].latitude = nil; sanitized[i].longitude = nil }
        UserDefaults.standard.set(try? JSONEncoder().encode(sanitized), forKey: Self.key)
        LogStore.shared.record(.vehicle, .normal, "本机车况已保存")
    }
    func clear() {
        history = []
        UserDefaults.standard.removeObject(forKey: Self.key)
        LogStore.shared.record(.vehicle, .normal, "已清除车况记录")
    }
}

func metric(_ n: Double?, _ unit: String = "", _ precision: Int = 0) -> String {
    guard let value = n else { return "—" }
    return String(format: "%.*f", precision, value) + unit
}

struct ImportButton: View {
    @EnvironmentObject var garage: Garage
    @State private var picker = false
    @State private var failure = false
    @State private var loading = false
    @State private var review: VehicleSnapshot?
    var body: some View {
        Button { picker = true } label: {
            Label(loading ? "读取中…" : "导入车况", systemImage: "square.and.arrow.down")
        }.disabled(loading)
        .fileImporter(isPresented: $picker, allowedContentTypes: [.json]) { result in
            guard case .success(let url) = result else { return }
            loading = true
            DispatchQueue.global(qos: .userInitiated).async {
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let value = Self.read(url)
                DispatchQueue.main.async {
                    loading = false
                    if let item = value { review = item }
                    else { failure = true; LogStore.shared.record(.vehicle, .error, "车况文件无效或读取失败") }
                }
            }
        }
        .alert("无法导入", isPresented: $failure) { Button("知道了") {} } message: { Text("请检查文件是否可读、包含车况字段且不超过 1 MB。") }
        .confirmationDialog("添加到 MG7 本机记录？", isPresented: Binding(get: { review != nil }, set: { if !$0 { review = nil } }), titleVisibility: .visible, presenting: review) { item in
            Button("确认导入") { garage.append(item) }
            Button("取消", role: .cancel) { }
        } message: { item in
            Text("油量 \(metric(item.fuel,"%")) · 续航 \(metric(item.range," km")) · 里程 \(metric(item.mileage," km"))。请按同一辆车的时间顺序导入。")
        }
    }
    nonisolated static func read(_ url: URL) -> VehicleSnapshot? {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let bytes = try? file.read(upToCount: 1048577), bytes.count <= 1048576,
              let json = try? JSONSerialization.jsonObject(with: bytes) as? [String:Any] else { return nil }
        let car = VehicleSnapshot(json: json)
        return car.valid ? car : nil
    }
}
