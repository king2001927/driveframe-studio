import Foundation

@main
struct TelemetryTest {
    static func main() throws {
        let start = Date()
        let car = VehicleSnapshot(json: ["data": #"""
        {"vehicle_value":{"fuel_level_prc":63,"fuel_range":428,"odometer":16318,
        "interior_temperature":21.5,"front_left_tyre_pressure":230,"front_right_tyre_pressure":240,
        "rear_left_tyre_pressure":250,"rear_right_tyre_pressure":260},
        "vehicle_state":{"lock":true,"climate":false,"driver_door":false,"sunroof":true,"boot":1}}
        """#])
        precondition(car.valid && car.date >= start && car.date <= Date())
        precondition(car.fuel == 63 && car.range == 428 && car.mileage == 16318)
        precondition(car.temperature == 21.5 && car.locked == true && car.ac == false)
        precondition(car.tires == [2.3, 2.4, 2.5, 2.6])
        precondition(car.openings == ["左前门": false, "天窗": true])
        let encoded = try JSONEncoder().encode(car)
        let copy = try JSONDecoder().decode(VehicleSnapshot.self, from: encoded)
        precondition(copy.date == car.date && copy.tires == car.tires && copy.openings == car.openings)

        let bad: [String: Any] = ["fuel_level_prc": true, "fuel_range": "400", "odometer": Double.nan,
            "interior_temperature": -40, "rear_left_tyre_pressure": 0, "soc": 90, "fuel_level": 3]
        let unknown = VehicleSnapshot(json: ["vehicle_value": bad, "vehicle_state": ["lock": 1], "fuelPct": 85])
        precondition(!unknown.valid && unknown.tires == [nil, nil, nil, nil])
        precondition(!VehicleSnapshot(json: ["fuelPct": 101, "rangeKm": -1]).valid)
        precondition(VehicleSnapshot(json: ["vehicle_state": ["boot": false]]).valid)
        let flat = VehicleSnapshot(json: ["items": [["fuelPct": "0", "lockStatus": "0"]],
                                         "tirePressureBar": ["2.2", NSNull()] as [Any]])
        precondition(flat.fuel == 0 && flat.locked == false && flat.tires == [2.2, nil, nil, nil])

        func merged(_ time: Double) -> VehicleSnapshot {
            let aux = ["vehicle_value": ["fuel_level_prc": 40.0, "fuel_range": 300.0, "update_time": time]]
            return VehicleSnapshot(json: ["data": ["vehicle_value": ["fuel_level_prc": 50.0, "update_time": 1.6e12]],
                                          "__chejingFuel": ["payload": aux]])
        }
        precondition(merged(1.5e12).fuel == 50 && merged(1.5e12).range == 300)
        precondition(merged(1.7e12).fuel == 40)

        func point(_ auth: Any, _ lat: Any, _ time: Double) -> VehicleSnapshot {
            let p: [String: Any] = ["latitude": lat, "longitude": "121.5", "update_time": time]
            return VehicleSnapshot(json: ["vehicle_security": ["position_authorization_status": auth],
                                          "vehicle_position": p])
        }
        let pos = point(true, "31.2", 1.6e12)
        precondition(pos.latitude == 31.2 && pos.longitude == 121.5 && !pos.valid)
        precondition(point(1, "31.2", 1.6e12).latitude == nil)
        precondition(point(true, "91", 1.6e12).longitude == nil)
        precondition(point(true, 31.2, 1.6e12).latitude == nil)
        precondition(point(true, "31.2", 1e12).latitude == nil)
        precondition(point(true, "31.2", 9e12).latitude == nil)

        func old(_ km: Double, _ pct: Double) -> VehicleSnapshot {
            VehicleSnapshot(json: ["odometerKm": km, "fuelPct": pct])
        }
        let previous = old(16238, 74)
        precondition(car.consumption(since: previous, capacity: 65) == 8.9375)
        precondition(car.consumption(since: old(16312, 63), capacity: 65) == 0)
        for sample in [old(16313, 70), old(16319, 70), old(-1, 70), old(16238, 62), old(16238, 101), unknown] {
            precondition(car.consumption(since: sample, capacity: 65) == nil)
        }
        for capacity in [0.0, -1, Double.infinity, Double.nan] {
            precondition(car.consumption(since: previous, capacity: capacity) == nil)
        }
        let example = EnergyPair([],example:true)
        precondition(example.distance == 80 && example.rate == 8.9375 && example.current?.doorsClosed == true)
        precondition(EnergyPair([]).rate == nil && EnergyPair([previous]).rate == nil)
        precondition(EnergyPair([previous,car]).rate == nil)
        var partial = VehicleSnapshot(json:["vehicle_state":["driver_door":false,"passenger_window":true]])
        precondition(partial.doorsClosed == nil && partial.windowsClosed == false && partial.alert == "1 处未关")
        partial.openings["右前窗"] = false
        precondition(partial.windowsClosed == nil && partial.alert == "部分未上报")
        for key in VehicleSnapshot.doors + VehicleSnapshot.windows { partial.openings[key] = false }
        precondition(partial.alert == "全部关闭" && partial.windowsClosed == true && partial.doorsClosed == true)
        partial.openings["引擎盖"] = true; partial.openings["天窗"] = true
        precondition(partial.alert == "2 处未关" && partial.windowsClosed == false && partial.doorsClosed == false)
        precondition(example.current?.pressure(4) == nil && example.current?.pressure(0) == 2.3)
        var end = old(16243,72); end.tankLiters = 65
        precondition(EnergyPair([previous,end]).rate == nil)
        end.mileage = 16318; end.fuel = 83
        precondition(EnergyPair([previous,end]).rate == nil)
        print("TelemetryTest passed: closures, tires, sample isolation, capacity, refueling, distance")
    }
}
