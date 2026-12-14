import SwiftUI
import MapKit
import UIKit

private func reading(_ n:Double?, _ suffix:String) -> String {
    guard let v = n, v.isFinite else { return "—" }
    return v.formatted(.number.precision(.fractionLength(0...2))) + suffix
}
private func yes(_ state:Bool?, _ a:String,_ b:String) -> String { state.map { $0 ? a : b } ?? "—" }
private func stamp(_ date: Date) -> String { date.formatted(date:.numeric,time:.standard) }

struct Details: View {
    @EnvironmentObject private var garage: Garage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    var snapshot: VehicleSnapshot? = nil
    private var car: VehicleSnapshot? { snapshot ?? garage.latest }
    private var time: String {
        if let snapshot = snapshot { return "历史快照  " + stamp(snapshot.date) }
        if garage.example { return "MG7 燃油 · 演示快照 · 只读" }
        if let t = car?.reportedAt { return "车辆上报  " + stamp(t) }
        if let t = car?.date { return "本机快照  " + stamp(t) }
        return "尚未同步 · 预览版未连接车辆"
    }
    var body: some View {
        ScrollView {
            VStack(spacing:13) {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName:"chevron.left").font(.headline).foregroundColor(CJ.blue).frame(width:42,height:42).background(CJ.card,in:Circle())
                    }.accessibilityLabel("返回首页")
                    Spacer()
                    VStack(spacing:4) {
                        Text("车况详情").font(.system(size:18,weight:.bold))
                        Text("MG7 · 燃油").tracking(1.4).font(.caption2).foregroundColor(CJ.muted)
                    }
                    Spacer(); SnapshotRefresh()
                }
                Text(time).font(.caption).foregroundColor(CJ.muted)
                summary
                doors
                TirePanel(car:car,detail:true)
                Text("显示最近一次读取的车况，未上报的项目以「—」表示。")
                    .font(.caption).foregroundColor(CJ.muted).multilineTextAlignment(.center)
            }.padding(16).frame(maxWidth:640).frame(maxWidth:.infinity)
        }.background(CJ.bg.ignoresSafeArea()).foregroundColor(CJ.ink).navigationBarHidden(true)
    }
    private func field(_ label:String, _ value:String, warn:Bool = false) -> some View {
        VStack(spacing:5) {
            Text(label).font(.caption).foregroundColor(CJ.muted)
            Text(value).font(.system(size:14,weight:.semibold)).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1)
                .foregroundColor(warn ? CJ.orange : value == "—" ? CJ.muted : CJ.ink)
        }.frame(maxWidth:.infinity)
    }
    private var summary: some View {
        VStack(spacing:16) {
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3), count:3),spacing:18) {
                field("剩余油量",reading(car?.fuel,"%")); field("剩余续航",reading(car?.range," km"))
                field("总里程",reading(car?.mileage," km")); field("车内温度",reading(car?.temperature," °C"))
                field("空调",yes(car?.ac,"已开启","已关闭"))
                field("中央门锁",yes(car?.locked,"已锁止","未锁止"),warn:car?.locked == false)
            }
            if let t = car?.fuelAt, t != car?.reportedAt { Text("油量上报 " + stamp(t)).font(.caption).foregroundColor(CJ.muted) }
            if let t = car?.rangeAt, t != car?.reportedAt { Text("续航上报 " + stamp(t)).font(.caption).foregroundColor(CJ.muted) }
        }.padding(.vertical,18).padding(.horizontal,6)
        .background(LinearGradient(colors:[scheme == .dark ? Color(red:0.12,green:0.21,blue:0.35) : Color(red:0.87,green:0.93,blue:1),CJ.card],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
        .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(CJ.line,lineWidth:0.8))
    }
    private func state(_ name:String) -> some View {
        let open = car?.openings[name]
        return Text(yes(open,"已打开","已关闭")).frame(maxWidth:.infinity).foregroundColor(open == true ? CJ.orange : open == nil ? CJ.muted : CJ.ink)
    }
    private var doors: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Image(systemName:"rectangle.split.2x1").foregroundColor(CJ.blue)
                Text("车门与车窗").font(.headline); Spacer()
                Text(car?.alert ?? "").font(.caption).foregroundColor((car?.openCount ?? 0)>0 ? CJ.orange : CJ.muted)
            }.padding(.bottom,12)
            HStack(spacing:0) {
                ForEach(["位置","车门","车窗"],id:\.self) { name in Text(name).frame(maxWidth:.infinity) }
            }.padding(.vertical,9).font(.system(size:13)).foregroundColor(CJ.muted).background(CJ.inset,in:RoundedRectangle(cornerRadius:10))
            ForEach(VehicleSnapshot.positions,id:\.self) { pos in
                HStack(spacing:0) {
                    Text(pos).frame(maxWidth:.infinity).foregroundColor(CJ.muted)
                    state(pos+"门"); state(pos+"窗")
                }.font(.system(size:14)).padding(.vertical,9)
                Divider()
            }
            HStack(spacing:0) {
                ForEach(["引擎盖","天窗","后备箱"],id:\.self) { name in
                    field(name,yes(car?.openings[name],"已打开","已关闭"),warn:car?.openings[name] == true)
                }
            }.padding(.top,14)
        }.cjCard()
    }
}

struct TirePanel: View {
    let car: VehicleSnapshot?
    let detail: Bool
    var body: some View {
        VStack(spacing:12) {
            if detail {
                HStack { Image(systemName:"circle.grid.cross").foregroundColor(CJ.blue); Text("四轮胎压").font(.headline); Spacer(); Text("单位 bar").font(.caption).foregroundColor(CJ.muted) }
            } else { HStack { CJTitle("circle.grid.cross","四轮胎压","单位 bar"); Spacer() } }
            HStack(spacing:4) {
                VStack(spacing:17) { wheel(0); wheel(2) }
                Canvas { c, size in
                    c.scaleBy(x:size.width/82, y:size.height/106)
                    let edge = Color(red:0.51,green:0.72,blue:1)
                    let glass = Color(red:0.08,green:0.14,blue:0.23)
                    var arrow = Path(); arrow.addLines([CGPoint(x:34,y:9), CGPoint(x:41,y:3),CGPoint(x:48,y:9)])
                    c.stroke(arrow,with:.color(edge),lineWidth:1.5)
                    for x in [12,58] { for y in [26,72] {
                        let rect = CGRect(x:x,y:y,width:12,height:20)
                        c.fill(Path(roundedRect:rect,cornerRadius:4),with:.color(Color(red:0.35,green:0.52,blue:0.76)))
                    } }
                    var body = Path(); body.move(to:CGPoint(x:22,y:34))
                    body.addCurve(to:CGPoint(x:41,y:17),control1:CGPoint(x:22,y:22),control2:CGPoint(x:28,y:17))
                    body.addCurve(to:CGPoint(x:60,y:34),control1:CGPoint(x:54,y:17),control2:CGPoint(x:60,y:22))
                    body.addLine(to:CGPoint(x:60,y:86)); body.addQuadCurve(to:CGPoint(x:41,y:101),control:CGPoint(x:60,y:101))
                    body.addQuadCurve(to:CGPoint(x:22,y:86),control:CGPoint(x:22,y:101)); body.closeSubpath()
                    c.fill(body,with:.color(Color(red:0.28,green:0.46,blue:0.68))); c.stroke(body,with:.color(edge),lineWidth:1)
                    for pts in [[[26,46],[30,36],[41,33],[52,36],[56,46],[50,50],[32,50]],[[29,80],[34,76],[48,76],[53,80],[50,89],[32,89]]] {
                        var pane = Path(); pane.addLines(pts.map { CGPoint(x:$0[0],y:$0[1]) }); pane.closeSubpath()
                        c.fill(pane,with:.color(glass)); c.stroke(pane,with:.color(edge),lineWidth:1)
                    }
                    for x in [28,54] {
                        var line = Path(); line.addLines([CGPoint(x:x,y:52),CGPoint(x:x,y:73)])
                        c.stroke(line,with:.color(edge),style:StrokeStyle(lineWidth:1,dash:[2,3]))
                    }
                }.frame(width:78,height:105).accessibilityHidden(true)
                VStack(spacing:17) { wheel(1); wheel(3) }
            }
        }.cjCard()
    }
    private func wheel(_ i:Int) -> some View {
        VStack(spacing:2) {
            Text(VehicleSnapshot.positions[i]).font(.caption).foregroundColor(CJ.muted)
            Text(metric(car?.pressure(i),"",2)).font(.headline.monospacedDigit())
        }.frame(maxWidth:.infinity)
    }
}

struct EnergyBoard: View {
    @EnvironmentObject var garage: Garage
    var pair: EnergyPair { garage.pair }
    var body: some View {
        VStack(spacing:13) {
            HStack { Text("能耗分析").font(.title3.bold()); Spacer(); Text(garage.example ? "只读样本" : "本机快照").foregroundColor(CJ.blue).font(.caption.bold()) }
            VStack(alignment:.leading,spacing:14) {
                CJTitle("bolt","区间能耗", garage.example ? "MG7 燃油 · 演示快照" : "我的 MG7 · 燃油")
                Text(pair.distance.map { "区间里程 " + reading($0," km") } ?? "未获得有效区间里程").font(.subheadline)
                EnergyReadout(pair:pair)
                Text("按两次里程与油量变化估算，仅供参考。").font(.caption).foregroundColor(CJ.muted)
            }.cjCard()
            VStack(alignment:.leading,spacing:14) {
                CJTitle("square.grid.2x2","快照对比","前次与本次两个采样点")
                if pair.current?.mileage != nil || pair.previous?.mileage != nil { compare("里程表",pair.previous?.mileage,pair.current?.mileage," km") }
                if pair.current?.fuel != nil || pair.previous?.fuel != nil { compare("油量",pair.previous?.fuel,pair.current?.fuel,"%") }
                if pair.current?.mileage == nil && pair.previous?.mileage == nil && pair.current?.fuel == nil && pair.previous?.fuel == nil { Text("没有可对比的快照读数。").font(.footnote).foregroundColor(CJ.muted) }
            }.cjCard()
            Toggle("查看 0.6.2 只读样本",isOn:$garage.example).tint(CJ.blue).font(.subheadline).cjCard()
        }
    }
    private func compare(_ name:String,_ first:Double?,_ last:Double?,_ unit:String) -> some View {
        VStack(alignment:.leading, spacing:8) {
            Text(name).font(.subheadline.bold()); HStack(spacing:10) {
                point("前次",first,unit); point("本次",last,unit)
            }
        }
    }
    private func point(_ name:String,_ value:Double?,_ unit:String) -> some View {
        VStack(alignment:.leading,spacing:7) {
            Text(name).foregroundColor(CJ.muted).font(.caption)
            Text(reading(value,unit)).font(.subheadline.bold()).lineLimit(1).minimumScaleFactor(0.65)
            if unit == "%", let n = value { ProgressView(value:n,total:100).tint(.orange) }
        }.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(CJ.inset,in:RoundedRectangle(cornerRadius:12))
    }
}
struct EnergyReadout: View {
    let pair: EnergyPair
    var body: some View {
        if let rate = pair.rate {
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text("平均油耗").font(.subheadline); Spacer()
                Text(metric(rate,"",2)).font(.title2.bold().monospacedDigit()).foregroundColor(CJ.blue)
                Text("L/100 km").font(.caption).foregroundColor(CJ.muted)
            }
        } else { Text(pair.reason).font(.footnote).foregroundColor(CJ.muted) }
    }
}

struct PositionPage: View {
    @EnvironmentObject var garage: Garage
    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:14) {
                CJHeader()
                CJHeading("车辆位置", "查看最新的本机车况快照")
                VStack(spacing:18) {
                CJTitle("location", "车辆位置", "仅显示获授权的位置")
            if let car = garage.latest, let lat = car.latitude, let lon = car.longitude {
                SnapshotMap(point: CLLocationCoordinate2D(latitude:lat, longitude:lon)).id(car.date).frame(height:320)
                Text("快照位置 · 非实时，坐标系可能存在偏差").font(.footnote).foregroundColor(.secondary)
            } else {
                Spacer()
                Image(systemName:"map.fill").font(.system(size:48)).foregroundColor(.blue)
                Text("暂无车辆位置").font(.title2.bold())
                Text("仅显示最近一次车况中已获授权的位置，退出应用后不保存坐标。不会使用手机位置代替车辆位置。 ").font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                Spacer()
            }
                }.cjCard()
            }.padding(16).frame(maxWidth:640).frame(maxWidth:.infinity)
        }.background(CJ.bg.ignoresSafeArea()).navigationBarHidden(true)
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
    @EnvironmentObject private var garage: Garage
    @State private var expanded: Bool
    let openEnergy: Bool
    init(openEnergy:Bool) {
        self.openEnergy = openEnergy
        _expanded = State(initialValue: openEnergy)
    }
    @EnvironmentObject private var sms: SMSFlow
    @AppStorage("theme") var theme = "system"
    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                CJHeader()
                CJHeading("我的", "账号、外观与能耗")
                VStack(alignment: .leading, spacing: 14) {
                    Text("外观").font(.headline)
                    Picker("外观", selection: $theme) {
                        Text("跟随系统").tag("system")
                        Text("浅色").tag("light")
                        Text("深色").tag("dark")
                    }.pickerStyle(.segmented)
                }.cjCard()
                NavigationLink(destination: LogCenter()) { row("slider.horizontal.3", "日志中心").cjCard() }.buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 14) {
                    NavigationLink(destination: SMSPage(flow:sms)) {
                        HStack(spacing: 8) {
                            CJTitle("lock.fill", "主账号短信登录", "名爵 MG7 · 燃油版")
                            Spacer(minLength: 0)
                            Text(sms.accountLabel)
                                .font(.caption.bold()).foregroundColor(CJ.blue)
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(CJ.soft, in: Capsule())
                            chevron
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Divider()
                    Text(sms.available ? "登录状态由账号服务确认。" : "还未接入短信服务，暂时无法发码。")
                        .font(.caption).foregroundColor(CJ.muted)
                }.cjCard()

                Button {
                    withAnimation { expanded.toggle() }
                    if expanded { scrollEnergy(proxy) }
                } label: {
                    HStack {
                        Image(systemName:"bolt").foregroundColor(CJ.blue)
                        Text("能耗分析").font(.headline); Spacer()
                        Image(systemName:"chevron.down").foregroundColor(CJ.blue).rotationEffect(.degrees(expanded ? 180 : 0))
                    }.cjCard()
                }.buttonStyle(.plain).id("energy")
                if expanded { EnergyBoard() }
                if !garage.history.isEmpty {
                    NavigationLink(destination: SavedSnapshots()) { row("clock", "历史快照").cjCard() }.buttonStyle(.plain)
                }
                ValueRow("车镜", "1.0.4 (104) · 原生预览")
                    .font(.caption).foregroundColor(CJ.muted).padding(.horizontal, 4)
            }.padding(17)
        }
        .background(CJ.bg.ignoresSafeArea())
        .navigationTitle("我的").navigationBarHidden(true)
        .onAppear { if openEnergy && expanded { scrollEnergy(proxy) } }
        }
    }
    private func scrollEnergy(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async { withAnimation { proxy.scrollTo("energy",anchor:.top) } }

    }

    private var chevron: some View {
        Image(systemName: "chevron.right").font(.caption.bold())
            .foregroundColor(CJ.muted).accessibilityHidden(true)
    }

    private func row(_ icon: String, _ title: String) -> some View {
        HStack {
            CJTitle(icon, title, "")
            Spacer()
            chevron
        }.frame(minHeight: 54).contentShape(Rectangle())
    }
}

private struct SavedSnapshots: View {
    @EnvironmentObject var garage: Garage
    @State private var confirm = false
    var body: some View {
        ScrollView {
            LazyVStack(spacing:12) {
                ForEach(Array(garage.history.indices.reversed()), id:\.self) { index in
                    if garage.history.indices.contains(index) {
                        let old = garage.history[index]
                        NavigationLink(destination:Details(snapshot:old)) {
                            CJTitle("clock",stamp(old.date),reading(old.mileage," km") + " · " + reading(old.fuel,"%")).cjCard()
                        }.buttonStyle(.plain)
                    }
                }
                if garage.history.isEmpty { Text("暂无历史快照").foregroundColor(CJ.muted) }
                else {
                    Button("清空历史快照",role:.destructive) { confirm = true }
                        .confirmationDialog("永久删除本机历史快照？",isPresented:$confirm,titleVisibility:.visible) {
                            Button("清空全部",role:.destructive) { garage.clear() }
                            Button("取消",role:.cancel) {}
                        }
                }
            }.padding(16)
        }.background(CJ.bg.ignoresSafeArea()).navigationBarHidden(false).navigationTitle("历史快照").navigationBarTitleDisplayMode(.inline)
    }
}
