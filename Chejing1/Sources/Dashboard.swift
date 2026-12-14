import SwiftUI
import UIKit

enum CJ {
    private static func adaptive(_ light: Int, _ dark: Int) -> Color {
        Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: CGFloat(rgb >> 16) / 255,
                           green: CGFloat((rgb >> 8) & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: 1)
        })
    }

    static let blue: Color = adaptive(0x1265CA, 0x438FFF)
    static let bg: Color = adaptive(0xF2F6FB, 0x090D1A)
    static let card: Color = adaptive(0xFFFFFF, 0x191E2A)
    static let muted: Color = adaptive(0x536884, 0x959DAD)
    static let soft: Color = adaptive(0xE7F1FF, 0x1B2E4B)
    static let ink = adaptive(0x15253D, 0xF5F7FC)
    static let line = adaptive(0xDDE6F2, 0x2C3342)
    static let inset = adaptive(0xEFF4FA, 0x222B3B)
    static let orange = adaptive(0xB85B00, 0xF7AB49)
    static let glow = adaptive(0xDCECFF, 0x101629)
    static let shadow = adaptive(0x224B80, 0x000000).opacity(0.07)
}

extension View {
    func cjCard() -> some View {
        padding(17).frame(maxWidth: .infinity, alignment: .leading).cjSurface()
    }

    fileprivate func cjSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return background(shape.fill(CJ.card).shadow(color: CJ.shadow, radius: 10, y: 4))
            .overlay(shape.strokeBorder(CJ.line, lineWidth: 0.8))
    }
}

struct CJHeading: View {
    let title: String, subtitle: String
    init(_ title: String, _ subtitle: String) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.title2.bold()).foregroundColor(CJ.ink).accessibilityAddTraits(.isHeader)
            if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundColor(CJ.muted) }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct CJTitle: View {
    let icon: String, title: String, subtitle: String
    init(_ icon: String, _ title: String, _ subtitle: String) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 18, weight: .medium))
                .foregroundColor(CJ.blue).frame(width: 36, height: 36)
                .background(CJ.soft, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline).foregroundColor(CJ.ink)
                if !subtitle.isEmpty { Text(subtitle).font(.caption).foregroundColor(CJ.muted) }
            }
        }.accessibilityElement(children: .combine)
    }
}

struct Dashboard: View {
    @EnvironmentObject var garage: Garage
    let openEnergy: () -> Void
    var car: VehicleSnapshot? { garage.latest }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                hero
                controls
                fuelCard
                status
                energyPeek
            }
            .padding(16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .foregroundColor(CJ.ink)
        .background(RadialGradient(colors: [CJ.glow, CJ.bg], center: .top,
                                   startRadius: 0, endRadius: 255).ignoresSafeArea())
        .navigationBarHidden(true)
    }

    private var hero: some View {
        VStack(spacing: 0) {
            HStack {
                roundIcon("car", CJ.blue).accessibilityHidden(true)
                VStack(spacing: 4) {
                    Text("我的 MG7").font(.system(size: 18, weight: .bold))
                    Text("车镜 · MG FUSION").tracking(1.35).font(.system(size: 9)).foregroundColor(CJ.muted)
                }.frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
                SnapshotRefresh()
            }
            HStack(spacing: 8) {
                Text("燃油").foregroundColor(CJ.blue)
                    .padding(.horizontal, 12).frame(minHeight: 24).background(CJ.soft, in: Capsule())
                Text(garage.example ? "演示快照" : car == nil ? "未同步" : "本机快照")
                    .padding(.horizontal, 12).frame(minHeight: 24).background(CJ.inset, in: Capsule())
            }.font(.caption2.weight(.semibold)).padding(.top, 16)
            Image("MG7").resizable().scaledToFit()
                .shadow(color: .black.opacity(0.15), radius: 12, y: 12)
                .frame(minHeight: 196, maxHeight: 260)
                .background(Ellipse().fill(CJ.blue.opacity(0.13)).frame(height: 70).blur(radius: 24).offset(y: 50))
                .padding(.horizontal, -6).padding(.top, 8)
                .accessibilityLabel("名爵 MG7 燃油车示意图")
        }
    }

    private func roundIcon(_ icon: String, _ color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundColor(color)
            .frame(width: 42, height: 42)
            .background(Circle().fill(CJ.card).shadow(color: CJ.shadow, radius: 10, y: 4))
            .frame(width: 44, height: 44)
    }

    private var controls: some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                control("lock", "锁车")
                control("lock.open", "解锁")
                control("snowflake", "空调")
                control("shippingbox", "后备箱")
                control("megaphone", "寻车")
            }
            .disabled(true)
            .accessibilityHidden(true)
            Text("远程车控未接入，已禁用").font(.caption2).foregroundColor(CJ.muted)
        }
        .padding(.horizontal, 8).padding(.vertical, 12).cjSurface()
    }

    private func control(_ icon: String, _ name: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 21, weight: .medium))
                .foregroundColor(CJ.blue.opacity(0.62)).frame(width: 46, height: 46)
                .background(CJ.soft, in: Circle())
            Text(name).font(.caption2).foregroundColor(CJ.muted).lineLimit(1).minimumScaleFactor(0.7)
        }.frame(maxWidth: .infinity)
    }

    private var fuelCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                figure("剩余油量", car?.fuel, "%")
                CJ.line.frame(width: 1)
                figure("剩余续航", car?.range, "km").padding(.leading, 20)
            }.fixedSize(horizontal: false, vertical: true)
            ProgressView(value: car?.fuel ?? 0, total: 100)
                .tint(.orange).padding(.top, 15)
                .accessibilityLabel("剩余油量").accessibilityValue(metric(car?.fuel, "%"))
            Group {
                if garage.example { Text("0.6.2 只读样本 · 演示数据") } else if let car = car {
                    Text("记录于 \(car.date.formatted()) · 非实时车况")
                } else {
                    Text("尚无本机记录 · 在线同步未接入")
                }
            }.font(.caption2).foregroundColor(CJ.muted).padding(.top, 9)
        }.cjCard()
    }

    func figure(_ label: String, _ amount: Double?, _ unit: String) -> some View {
        let fuel = unit == "%"
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: fuel ? "fuelpump" : "car").foregroundColor(fuel ? CJ.orange : CJ.blue)
                    .accessibilityHidden(true)
                Text(label).font(.footnote).foregroundColor(CJ.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(metric(amount)).font(.system(size: 30, weight: .bold)).monospacedDigit()
                Text(unit).font(.footnote).foregroundColor(CJ.muted)
            }.lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    private var status: some View {
        VStack(spacing:12) {
            NavigationLink(destination:Details()) {
                HStack(spacing:10) {
                    Image(systemName:"square.grid.2x2").foregroundColor(CJ.blue)
                    Text("车况详情").font(.headline); Spacer()
                    if let car = car, car.openCount > 0 || car.locked == false {
                        Text(car.openCount > 0 ? car.alert : "未锁止").font(.caption).foregroundColor(CJ.orange)
                    }
                    Image(systemName:"chevron.right").font(.footnote).foregroundColor(CJ.muted)
                }.frame(minHeight:44).contentShape(Rectangle())
            }.buttonStyle(.plain)
            LazyVGrid(columns:[GridItem(.flexible()), GridItem(.flexible())],spacing:10) {
                item("车锁状态","lock",car?.locked.map { $0 ? "已锁止":"未锁止" } ?? "—",car?.locked == false)
                item("车门状态","rectangle.split.2x1",car?.doorsClosed.map { $0 ? "全部关闭":"有车门未关" } ?? "—",car?.doorsClosed == false)
                item("车窗状态","rectangle",car?.windowsClosed.map { $0 ? "已关闭":"未关闭" } ?? "—",car?.windowsClosed == false)
                item("车内温度","thermometer",metric(car?.temperature," °C",1))
                item("总里程","speedometer",metric(car?.mileage," km"))
                item("空调状态","snowflake",car?.ac.map { $0 ? "已开启":"已关闭" } ?? "—")
            }
            TirePanel(car:car,detail:false)
        }
    }
    private func item(_ label:String,_ icon:String,_ amount:String,_ warning:Bool = false) -> some View {
        HStack(spacing:9) {
            Image(systemName:icon).font(.title3).foregroundColor(CJ.blue).frame(width:38,height:38).background(CJ.soft,in:Circle())
            VStack(alignment:.leading, spacing:4) {
                Text(label).font(.caption2).foregroundColor(CJ.muted)
                Text(amount).font(.system(size:14,weight:.semibold)).monospacedDigit().foregroundColor(warning ? CJ.orange : CJ.ink).lineLimit(1).minimumScaleFactor(0.6)
            }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).cjSurface()
    }
    private var energyPeek: some View {
        VStack(spacing:12) {
            VStack(alignment:.leading,spacing:14) {
                CJTitle("bolt","能耗速览","两次快照的百公里均值")
                EnergyReadout(pair:garage.pair)
                Button(action:openEnergy) {
                    HStack { Text("查看能耗分析"); Spacer(); Image(systemName:"arrow.right") }
                        .font(.subheadline.bold()).foregroundColor(CJ.blue).padding(13).background(CJ.soft,in:RoundedRectangle(cornerRadius:12))
                }
            }.cjCard()
            Text(garage.example ? "0.6.2 只读样本 · 演示数据" : car == nil ? "尚未同步" : "本机快照 · 非实时").font(.caption).foregroundColor(CJ.muted)
        }
    }
}
struct SnapshotRefresh: View {
    @State private var notice = false
    @EnvironmentObject var garage: Garage
    var body: some View {
        Button { notice = true } label: {
            Image(systemName:"arrow.clockwise").font(.title3).foregroundColor(CJ.muted).frame(width:42,height:42).background(CJ.card,in:Circle())
        }.accessibilityLabel("刷新车况").alert("车况刷新",isPresented:$notice) {
            Button("知道了",role:.cancel) {}
        } message: { Text(garage.example ? "当前为只读演示样本，可在我的 → 能耗分析关闭。" : "本预览版尚未连接车辆，暂时无法刷新在线车况。") }
    }
}
struct ValueRow: View {
    let name:String, value:String
    init(_ n:String,_ v:String) { name = n; value = v }
    var body: some View { HStack { Text(name); Spacer(); Text(value).foregroundColor(.secondary) } }
}

struct CJHeader: View {
    var body: some View {
        HStack {
            Image(systemName: "car").foregroundColor(CJ.blue).frame(width: 42,height: 42).background(CJ.card,in: Circle())
            Spacer()
            VStack(spacing: 4) {
                Text("我的 MG7").font(.system(size:18,weight:.bold))
                Text("车镜 · MG FUSION").tracking(1.35).font(.system(size:9)).foregroundColor(CJ.muted)
            }
            Spacer()
            SnapshotRefresh()
        }.font(.title3).padding(.bottom, 6)
    }
}

struct CJDock: View {
    @Binding var tab: Int
    let names = ["首页", "钥匙", "位置", "我的"]
    let icons = ["house", "key", "location", "gearshape"]
    var body: some View {
        HStack(spacing:3) {
            ForEach(0..<4) { i in
                Button { tab = i } label: {
                    VStack(spacing:5) {
                        Image(systemName:icons[i]).font(.system(size:20,weight:.medium))
                        Text(names[i]).font(.caption2)
                    }.frame(maxWidth:.infinity,minHeight:58).foregroundColor(tab == i ? CJ.blue : CJ.muted)
                    .background(tab == i ? CJ.soft : Color.clear,in:RoundedRectangle(cornerRadius:19))
                }.accessibilityAddTraits(tab == i ? .isSelected : [])
            }
        }.buttonStyle(.plain).padding(6).cjSurface().padding(.horizontal,12).padding(.vertical,5)
    }
}
