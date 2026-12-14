import SwiftUI

struct Dashboard: View {
    @EnvironmentObject var garage: Garage
    @Environment(\.colorScheme) var scheme
    var car: VehicleSnapshot? { garage.latest }
    var dark: Bool { scheme == .dark }
    var panel: Color { dark ? Color(red: 0.087, green: 0.12, blue: 0.18) : .white }
    var body: some View {
        ScrollView {
            VStack(spacing: 15) {
                HStack {
                    Text("车镜").font(.largeTitle.bold())
                    Spacer()
                    NavigationLink(destination: Records()) { Image(systemName:"clock.arrow.circlepath").font(.title3).padding(11).background(panel,in:Circle()) }.accessibilityLabel("车况记录")
                }
                VStack(spacing: 0) {
                    HStack(alignment: .center) {
                        Text("MG7").font(.system(size: 29, weight: .bold, design: .rounded)).italic()
                        Text("燃油版").font(.footnote).foregroundColor(.secondary)
                        Spacer()
                        Label(car == nil ? "尚无记录" : "本机快照", systemImage:"circle.fill").font(.caption).foregroundColor(.blue)
                    }
                    Image("MG7").resizable().scaledToFit().accessibilityLabel("名爵 MG7 示意图")
                        .shadow(color: Color.black.opacity(0.15), radius: 9, y: 8)
                        .background(RadialGradient(colors:[.blue.opacity(0.21), .clear], center:.center,startRadius:2,endRadius:165))
                    HStack {
                        figure("剩余续航", car?.range, "km")
                        Spacer()
                        figure("剩余油量", car?.fuel, "%")
                    }.padding(.vertical, 13)
                    ProgressView(value: car?.fuel ?? 0, total:100).tint(.blue).accessibilityLabel("剩余油量").accessibilityValue(metric(car?.fuel,"%"))
                    Divider().padding(.vertical,16)
                    NavigationLink(destination: Details()) {
                        HStack {
                            Label("车况详情", systemImage:"car.fill")
                            Spacer()
                            Text(car?.locked.map { $0 ? "已锁止" : "未锁止" } ?? "—").foregroundColor(.secondary)
                            Image(systemName:"chevron.right").font(.caption.bold())
                        }.font(.subheadline)
                    }
                }.padding(20).background(panel,in:RoundedRectangle(cornerRadius:26))
                HStack {
                    value("车内温度", "thermometer", metric(car?.temperature,"°C",1))
                    Divider()
                    value("总里程", "speedometer", metric(car?.mileage," km"))
                    Divider()
                    value("空调", "wind", car?.ac.map { $0 ? "已开启" : "已关闭" } ?? "—")
                }.padding(.vertical,18).background(panel,in:RoundedRectangle(cornerRadius:21))
                HStack {
                    ImportButton().buttonStyle(.bordered)
                    Spacer()
                    NavigationLink(destination: EntryForm()) { Label("手动记录", systemImage:"plus") }.buttonStyle(.borderedProminent)
                }.padding(.horizontal,4)
                if let car = car { Text("记录于 \(car.date.formatted()) · 非实时车况").font(.caption).foregroundColor(.secondary) }
                else { Text("未连接在线服务，可手动记录或导入 JSON 车况。 ").font(.caption).foregroundColor(.secondary) }
                HStack { ForEach(["lock.fill","lock.open.fill","snowflake","shippingbox.fill","location.fill"], id:\.self) { icon in
                    Image(systemName:icon).frame(maxWidth:.infinity).foregroundColor(.secondary)
                } }.padding(16).background(panel,in:RoundedRectangle(cornerRadius:18)).accessibilityHidden(true)
                Text("远程车控尚未接通").font(.caption).foregroundColor(.secondary)
            }.padding(18)
        }.background((dark ? Color(red:0.038, green:0.06, blue:0.106) : Color(red:0.94,green:0.96,blue:0.99)).ignoresSafeArea())
        .navigationBarHidden(true)
    }
    func figure(_ label:String,_ amount:Double?,_ unit:String) -> some View {
        VStack(alignment:.leading,spacing:4) {
            Text(label).font(.caption).foregroundColor(.secondary)
            HStack(alignment:.firstTextBaseline,spacing:5) {
                Text(metric(amount)).font(.system(size:34,weight:.bold,design:.rounded))
                Text(unit).font(.subheadline).foregroundColor(.secondary)
            }
        }
    }
    func value(_ title:String,_ icon:String,_ text:String) -> some View {
        VStack(spacing:7) {
            Image(systemName:icon).foregroundColor(.blue)
            Text(text).font(.system(.subheadline,design:.rounded).bold()).lineLimit(1).minimumScaleFactor(0.7)
            Text(title).font(.caption).foregroundColor(.secondary)
        }.frame(maxWidth:.infinity)
    }
}

struct ValueRow: View {
    let name:String, value:String
    init(_ n:String,_ v:String) { name = n; value = v }
    var body: some View { HStack { Text(name); Spacer(); Text(value).foregroundColor(.secondary) } }
}
