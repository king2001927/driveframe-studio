import SwiftUI


@main @MainActor struct ChejingApp: App {
    // Energy shortcuts recreate Profile. Keep the account and resend timer outside it.
    @StateObject private var sms = SMSFlow(
        providerFactory: { MGAuthClient.configured() },
        hasSavedSession: { MGAccountStore.load() != nil }
    )
    @State private var tab = 0
    @State private var jump = 0
    @AppStorage("theme") var theme = "system"
    @StateObject private var garage = Garage()
    var body: some Scene {
        WindowGroup {
            ZStack {
                NavigationView { Dashboard { jump += 1; tab = 3 } }.id(tab == 0).opacity(tab == 0 ? 1:0).allowsHitTesting(tab == 0).accessibilityHidden(tab != 0)
                NavigationView { KeyHost() }.opacity(tab == 1 ? 1:0).allowsHitTesting(tab == 1).accessibilityHidden(tab != 1)
                NavigationView { PositionPage() }.opacity(tab == 2 ? 1:0).allowsHitTesting(tab == 2).accessibilityHidden(tab != 2)
                NavigationView { Profile(openEnergy: jump > 0) }.id(jump).opacity(tab == 3 ? 1:0).allowsHitTesting(tab == 3).accessibilityHidden(tab != 3)
            }.safeAreaInset(edge:.bottom, spacing:0) { CJDock(tab:$tab) }.navigationViewStyle(.stack).environmentObject(garage).environmentObject(sms)
                .preferredColorScheme(theme == "system" ? nil : (theme == "light" ? .light : .dark))
                .environment(\.locale, Locale(identifier: "zh_CN"))
                .onChange(of: tab) { newTab in
                    if newTab != 3 { sms.leavePage() }
                }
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
    @Published var example = false
    var pair: EnergyPair { EnergyPair(history,example:example) }
    var latest: VehicleSnapshot? { pair.current }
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
