import Foundation

struct VehicleSnapshot: Codable {
    var fuel: Double?          // %
    var range: Double?         // km
    var mileage: Double?       // km
    var temperature: Double?   // °C
    var locked: Bool?
    var ac: Bool?
    var tires: [Double?]       // bar，左前、右前、左后、右后
    var openings: [String: Bool]
    var latitude: Double?
    var longitude: Double?
    var valid: Bool = false
    var date: Date
    var tankLiters: Double?
    var reportedAt: Date?
    var fuelAt: Date?
    var rangeAt: Date?
    var doorSummary: Bool?
    var windowSummary: Bool?

    init(json: [String: Any]) {
        date = Date()
        openings = [:]
        let now = date.timeIntervalSince1970 * 1000
        func timestamp(_ value: Any?) -> Double? {
            guard let t = number(value), t >= 1e12, t <= now + 60_000 else { return nil }
            return t
        }
        var main = json
        let extra = main.removeValue(forKey: "__chejingFuel") as? Fields
        let data = vehicleData(main)
        let v = data["vehicle_value"] as? Fields ?? [:]
        let s = data["vehicle_state"] as? Fields ?? [:]
        tankLiters = number(data["tankLiters"]).flatMap { $0 > 0 ? $0 : nil }
        func at(_ value: Double?) -> Date? { value.map { Date(timeIntervalSince1970:$0/1000) } }
        reportedAt = at(timestamp(data["update_time"]) ?? timestamp(v["update_time"]) ?? timestamp(data["reportedAt"]))
        var closedStatusKnown = false
        if !v.isEmpty || !s.isEmpty {
            // MG 燃油车：严格区分 JSON 数字和布尔，不以电量、油格等替代油量。
            fuel = number(v["fuel_level_prc"])
            range = number(v["fuel_range"])
            mileage = number(v["odometer"])
            temperature = number(v["interior_temperature"])
            locked = boolean(s["lock"])
            ac = boolean(s["climate"])
            tires = ["front_left", "front_right", "rear_left", "rear_right"].map { wheel in
                guard let kPa = number(v[wheel + "_tyre_pressure"]), kPa > 0 else { return nil }
                return kPa / 100
            }
        } else {
            let rows = containers(data)
            func field<T>(_ keys: [String], _ parse: (Any?) -> T?) -> T? {
                for key in keys {
                    for row in rows {
                        if let result = parse(row[key]) { return result }
                    }
                }
                return nil
            }
            fuel = field(["fuel_level_prc", "fuelPct"], flexibleNumber)
            range = field(["fuel_range", "rangeKm"], flexibleNumber)
            mileage = field(["odometerKm", "mileage", "totalMileage", "veh_total_mileage"], flexibleNumber)
            temperature = field(["cabinTemp", "interiorTemp", "insideTemp", "vehicleInsideTemp"], flexibleNumber)
            locked = field(["locked", "lockStatus"], flexibleBool)
            ac = field(["acOn", "acRunning", "airConditionOn"], flexibleBool)
            doorSummary = field(["doorsClosed", "doors"], flexibleBool)
            windowSummary = field(["windowsClosed", "windowClosed"], flexibleBool)
            closedStatusKnown = doorSummary != nil || windowSummary != nil
            let bars = data["tirePressureBar"] as? [Any] ?? []
            tires = (0..<4).map { $0 < bars.count ? flexibleNumber(bars[$0]) : nil }
        }
        if let f = fuel, !(0...100).contains(f) { fuel = nil }
        if let r = range, !(0...5000).contains(r) { range = nil }
        fuelAt = fuel == nil ? nil : at(timestamp(v["update_time"])) ?? reportedAt
        rangeAt = range == nil ? nil : at(timestamp(v["update_time"])) ?? reportedAt
        if temperature == -40 { temperature = nil }

        // 兼容包仅逐项补缺或替换更新的燃油数据，不影响主包的车况与位置。
        if let payload = extra?["payload"] as? Fields {
            let other = vehicleData(payload)
            let values = other["vehicle_value"] as? Fields ?? [:]
            let a = timestamp(v["update_time"]) ?? timestamp(data["update_time"])
            let b = timestamp(values["update_time"]) ?? timestamp(other["update_time"])
            let newer = (b ?? 0) > (a ?? 0)
            if let f = number(values["fuel_level_prc"]), (0...100).contains(f), fuel == nil || newer { fuel = f; fuelAt = at(b) }
            if let r = number(values["fuel_range"]), (0...5000).contains(r), range == nil || newer { range = r; rangeAt = at(b) }
        }
        for (key, name) in [
            ("driver_door", "左前门"), ("passenger_door", "右前门"),
            ("rear_left_door", "左后门"), ("rear_right_door", "右后门"),
            ("boot", "后备箱"), ("bonnet", "引擎盖"),
            ("driver_window", "左前窗"), ("passenger_window", "右前窗"),
            ("rear_left_window", "左后窗"), ("rear_right_window", "右后窗"), ("sunroof", "天窗")
        ] {
            openings[name] = boolean(s[key])
        }
        if let security = data["vehicle_security"] as? Fields,
           boolean(security["position_authorization_status"]) == true,
           let position = data["vehicle_position"] as? Fields,
           let lat = decimal(position["latitude"]), let lon = decimal(position["longitude"]),
           abs(lat) <= 90, abs(lon) <= 180, abs(lat) + abs(lon) > 0.001,
           let t = timestamp(position["update_time"]), t > 1e12 {
            latitude = lat
            longitude = lon
        }
        // 与 recognized 一致，只有坐标不算读到车况。
        valid = fuel != nil || range != nil || mileage != nil || temperature != nil || locked != nil
            || ac != nil || closedStatusKnown || !openings.isEmpty || tires.contains { $0 != nil }
    }

    /// 油箱容量 L，返回 L/100 km。参考 logic.js 的 MG Linker 算法（杨家三郎，Apache-2.0），Swift 燃油版。
    func consumption(since old: VehicleSnapshot, capacity: Double) -> Double? {
        guard capacity.isFinite, capacity > 0,
              let start = old.mileage, start.isFinite, start >= 0,
              let end = mileage, end.isFinite, end - start > 5,
              let before = old.fuel, let after = fuel,
              (0...100).contains(before), (0...100).contains(after), before >= after else { return nil }
        let result = (before - after) / (end - start) * capacity
        return result.isFinite ? result : nil
    }
}

private typealias Fields = [String: Any]

// Foundation 将 JSON 布尔值桥接到两个单例；单用 as? Bool 会把 NSNumber(0/1) 也当布尔。
private func boolean(_ value: Any?) -> Bool? {
    guard let n = value as? NSNumber else { return nil }
    if n === NSNumber(value: true) { return true }
    if n === NSNumber(value: false) { return false }
    return nil
}

private func number(_ value: Any?) -> Double? {
    guard let n = value as? NSNumber, boolean(n) == nil, n.doubleValue.isFinite else { return nil }
    return n.doubleValue
}

private func decimal(_ value: Any?) -> Double? {
    guard let text = value as? String,
          let n = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)), n.isFinite else { return nil }
    return n
}

private func flexibleNumber(_ value: Any?) -> Double? { number(value) ?? decimal(value) }

private func flexibleBool(_ value: Any?) -> Bool? {
    if let b = boolean(value) { return b }
    if let n = number(value) { return n == 1 ? true : (n == 0 ? false : nil) }
    switch value as? String {
    case "true", "1": return true
    case "false", "0": return false
    default: return nil
    }
}

// 有界解包嵌套 JSON 字符串；不将不同包中的授权和位置拼接。
private func vehicleData(_ raw: Fields) -> Fields {
    var remaining = 1200
    func unpack(_ value: Any, _ depth: Int) -> Any {
        guard depth <= 8, remaining > 0 else { return NSNull() }
        if let text = value as? String {
            guard text.utf8.count <= 262144 else { return NSNull() }
            let first = text.first { !$0.isWhitespace }
            if first == "{" || first == "[",
               let nested = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                return unpack(nested, depth + 1)
            }
        } else if let dict = value as? Fields {
            remaining -= 1
            var result: Fields = [:]
            for (key, item) in dict.prefix(256) {
                if ["__proto__", "prototype", "constructor", "__chejingFuel"].contains(key) { continue }
                result[key] = unpack(item, depth + 1)
            }
            return result
        } else if let array = value as? [Any] {
            remaining -= 1
            return array.prefix(32).map { unpack($0, depth + 1) }
        }
        return value
    }
    let root = unpack(raw, 0) as? Fields ?? [:]
    if let data = root["data"] as? Fields { return data }
    let rows = containers(root)
    if let mg = rows.first(where: { row in
        ["vehicle_value", "vehicle_state", "vehicle_security", "vehicle_position"].contains { row[$0] != nil }
    }) { return mg }
    for row in rows {
        if let data = row["data"] as? Fields { return data }
    }
    return root
}

// 同名兼容字段优先取路径较短者。
private func containers(_ root: Fields) -> [Fields] {
    var rows: [(length: Int, fields: Fields)] = []
    func visit(_ value: Any, _ length: Int) {
        if let dict = value as? Fields {
            rows.append((length, dict))
            for key in dict.keys.sorted() {
                if let child = dict[key] { visit(child, length + key.utf16.count + 1) }
            }
        } else if let array = value as? [Any] {
            for (i, item) in array.enumerated() { visit(item, length + (i < 10 ? 3 : 4)) }
        }
    }
    visit(root, 0)
    return rows.sorted { $0.length < $1.length }.map { $0.fields }
}

extension VehicleSnapshot {
    static let positions = ["左前", "右前", "左后", "右后"]
    static let doors = positions.map { $0+"门" } + ["引擎盖","后备箱"]
    static let windows = positions.map { $0+"窗" } + ["天窗"]
    var openCount: Int { (Self.doors + Self.windows).filter { openings[$0] == true }.count }
    var alert: String {
        if openCount > 0 { return "\(openCount) 处未关" }
        let known = (Self.doors + Self.windows).filter { openings[$0] != nil }.count
        return known == 11 ? "全部关闭" : (known == 0 ? "" : "部分未上报")
    }
    func closed(_ names: [String], _ summary: Bool?) -> Bool? {
        let readings = names.compactMap { openings[$0] }
        if readings.contains(true) { return false }
        if readings.count == names.count { return true }
        return readings.isEmpty ? summary : nil
    }
    var doorsClosed: Bool? { closed(Self.doors,doorSummary) }
    var windowsClosed: Bool? { closed(Self.windows,windowSummary) }
    func pressure(_ i:Int) -> Double? {
        guard tires.indices.contains(i), let n = tires[i], n.isFinite, n > 0 else { return nil }; return n
    }
    // The two independent example points bundled in the 0.6.2 MG7 sample.
    static let examplePair = [
        VehicleSnapshot(json:["odometerKm":16238,"fuelPct":74]),
        VehicleSnapshot(json:["odometerKm":16318,"fuelPct":63,"rangeKm":428,"locked":true,"doorsClosed":true,"tirePressureBar":[2.3,2.4,2.3,2.4],"tankLiters":65])
    ]
}
struct EnergyPair {
    let previous: VehicleSnapshot?
    let current: VehicleSnapshot?
    let example: Bool
    init(_ history:[VehicleSnapshot], example:Bool = false) {
        self.example = example
        let samples = example ? VehicleSnapshot.examplePair : history
        current = samples.last; previous = samples.dropLast().last
    }
    var distance: Double? {
        guard let a = previous?.mileage, let b = current?.mileage, a >= 0, b > a, (b-a).isFinite else { return nil }
        return b-a
    }
    var rate: Double? {
        guard let before = previous, let after = current, let capacity = after.tankLiters else { return nil }
        return after.consumption(since:before,capacity:capacity)
    }
    var reason: String {
        guard current != nil else { return "尚未同步车辆，暂无快照。" }
        guard previous != nil else { return "只有本次快照，等待下一次车况更新。" }
        guard let km = distance else { return "缺少有效的区间里程。" }
        guard km > 5 else { return "区间里程需超过 5 km。" }
        guard let a = previous?.fuel, let b = current?.fuel else { return "两次快照的油量数据不完整。" }
        guard a >= b else { return "区间内油量上升，可能加过油，暂不估算。" }
        guard current?.tankLiters != nil else { return "缺少车辆油箱容积，暂无法估算油耗。" }
        return rate == nil ? "当前区间无法估算。" : ""
    }
}
