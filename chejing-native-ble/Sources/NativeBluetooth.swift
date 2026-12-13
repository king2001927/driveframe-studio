import Foundation
import CoreBluetooth

// No key material, authentication commands or arbitrary GATT writes cross this bridge.
final class NativeBluetooth: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Device {
        let peripheral: CBPeripheral
        var name: String
        var rssi: Int?
        var lastSeen: Date
        var lastSeenTick: TimeInterval
        var signalTick: TimeInterval?
        var services: [String]
    }
    var onEvent: (([String: Any]) -> Void)?
    private let securityContext = BLESecurityContext()
    private let handshake = BLEHandshakeDriver()
    private var connectionID: UUID?
    private var central: CBCentralManager?
    private var devices: [UUID: Device] = [:]
    private var selected: CBPeripheral?
    private var scanTimer: Timer?
    private var maintenanceTimer: Timer?
    private var scanDeadline: TimeInterval?
    private var waitingDeadline: TimeInterval?
    private var failureCode: String?
    private var lastRSSIRequest: TimeInterval = 0
    private var connectionTimer: Timer?
    private var lastPublish = -Double.infinity
    private var snapshotRevision: UInt64 = 0
    private var pendingServices: Set<CBUUID> = []
    private var compatibleServices = 0
    private var detectedCharacteristics: [String] = []
    private var inspectionTimer: Timer?
    private var inspectionComplete = false
    private var inspectionFailed = false
    private var disconnectingIDs: Set<UUID> = []
    private var transport: BLETransport?
    private var scanRequested = false
    private var linkState = "idle"
    private var message = "点击扫描附近蓝牙设备"

    override init() {
        super.init()
        maintenanceTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.maintain() }
    }
    deinit { scanTimer?.invalidate(); connectionTimer?.invalidate(); inspectionTimer?.invalidate(); maintenanceTimer?.invalidate() }
    private func maintain() {
        guard ensureContext() else { return }
        let tick = ProcessInfo.processInfo.systemUptime
        if scanRequested, let end = waitingDeadline, tick >= end {
            stopScan(); linkState = "unavailable"; failureCode = "bluetoothWaitTimeout"
            message = "等待蓝牙开启已超时；开启蓝牙后请重新扫描"; publish(); return
        }
        if let peripheral = selected, peripheral.state == .connected, transport == nil, tick - lastRSSIRequest >= 4 {
            lastRSSIRequest = tick; peripheral.readRSSI()
        }
        if scanRequested || selected != nil { publish(false) }
    }
    @discardableResult private func ensureContext() -> Bool {
        if securityContext.expireIfNeeded() {
            devices.removeAll()
            stopScan(); disconnect(reason: "登录会话已过期，蓝牙连接已清理，请重新登录", code: "sessionExpired", state: "accountExpired")
            return false
        }
        return true
    }
    private func manager() -> CBCentralManager {
        if let central { return central }
        let manager = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: true])
        central = manager
        return manager
    }
    private var permission: String {
        switch CBCentralManager.authorization {
        case .allowedAlways: return "allowed"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "notDetermined"
        @unknown default: return "unknown"
        }
    }
    private var radio: String {
        guard let central else { return "notInitialized" }
        switch central.state {
        case .poweredOn: return "on"
        case .poweredOff: return "off"
        case .unauthorized: return "unauthorized"
        case .unsupported: return "unsupported"
        case .resetting: return "resetting"
        case .unknown: return "unknown"
        @unknown default: return "unknown"
        }
    }
    private func recentSignal(_ device: Device, now: TimeInterval) -> Int? {
        guard let last = device.signalTick, now >= last, now - last <= 15 else { return nil }
        return device.rssi
    }
    func snapshot() -> [String: Any] {
        snapshotRevision &+= 1
        let tick = ProcessInfo.processInfo.systemUptime, selectedID = selected?.identifier.uuidString
        let listed = devices.values.sorted {
            BLEDiscoveryPolicy.orderedBefore(id: $0.peripheral.identifier.uuidString, rssi: recentSignal($0, now: tick), selected: selectedID,
                otherID: $1.peripheral.identifier.uuidString, otherRSSI: recentSignal($1, now: tick))
        }.map { device -> [String: Any] in
            let age = BLEDiscoveryPolicy.age(lastSeen: device.lastSeenTick, now: tick)
            let recentSignal = device.signalTick.map { tick - $0 <= 15 && tick >= $0 } ?? false
            let signal: Any = recentSignal ? (device.rssi.map { $0 as Any } ?? NSNull()) : NSNull()
            return ["id": device.peripheral.identifier.uuidString, "name": device.name, "rssi": signal,
                    "ageSeconds": age.isFinite ? age : 999, "services": device.services,
                    "connected": selected?.identifier == device.peripheral.identifier && device.peripheral.state == .connected]
        }
        var result: [String: Any] = ["state": linkState, "permission": permission, "radio": radio,
                "scanning": central?.isScanning ?? false, "scanRequested": scanRequested, "devices": listed,
                "scanRemaining": scanDeadline.map { max(0, $0 - tick) } ?? 0,
                "selectedDeviceID": selectedID.map { $0 as Any } ?? NSNull(),
                "disconnectingIDs": disconnectingIDs.map { $0.uuidString },
                "failureCode": failureCode.map { $0 as Any } ?? NSNull(),
                "message": message, "authenticated": false, "digitalKeyReady": false,
                "compatibleGATT": inspectionComplete && !inspectionFailed && compatibleServices == 1, "characteristics": detectedCharacteristics,
                "linkConnected": selected?.state == .connected, "protocolReady": linkState == "transportReady"]
        for (key, value) in securityContext.publicStatus() { result[key] = value }
        result["revision"] = snapshotRevision
        result["nativeVersion"] = "0.5.1"
        result["handshakePhase"] = handshake.phase
        result["handshakeCoreImplemented"] = true
        return result
    }
    private func publish(_ force: Bool = true) {
        let tick = ProcessInfo.processInfo.systemUptime
        if !force && tick - lastPublish < 0.5 { return }
        lastPublish = tick
        onEvent?(snapshot())
    }
    func setContext(account: String?, vehicle: String?, expiresAt: Date?) throws {
        do {
            let changed = try securityContext.update(account: account, vehicle: vehicle, expiresAt: expiresAt)
            if changed {
                stopScan(); disconnect(reason: account == nil ? "账号已退出，旧蓝牙连接已清理" : "账号或车辆已变化，旧蓝牙连接已清理")
                devices.removeAll()
            }
            publish()
        } catch {
            stopScan(); disconnect(reason: "账号车辆上下文无效，旧连接已清理", code: "invalidContext"); devices.removeAll(); publish()
            throw error
        }
    }
    func startScan() {
        guard ensureContext() else { return }
        guard !scanRequested else { publish(); return }
        if selected != nil { disconnect() }
        scanRequested = true; failureCode = nil
        waitingDeadline = ProcessInfo.processInfo.systemUptime + 20
        scanDeadline = nil
        devices.removeAll()
        let manager = self.manager()
        if manager.state == .poweredOn { scanNow() }
        else { linkState = "waitingForBluetooth"; message = "等待系统蓝牙权限或蓝牙开启"; publish() }
    }
    private func scanNow() {
        guard scanRequested, central?.state == .poweredOn, central?.isScanning != true else { return }
        scanTimer?.invalidate(); waitingDeadline = nil
        scanDeadline = ProcessInfo.processInfo.systemUptime + 12
        linkState = "scanning"; message = "正在扫描附近设备，扫描结果不代表车辆钥匙"
        // Discovery only: no pairing, GATT reads, writes or vehicle commands.
        central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in self?.stopScan() }
        publish()
    }
    func stopScan() {
        scanRequested = false; scanDeadline = nil; waitingDeadline = nil
        central?.stopScan(); scanTimer?.invalidate(); scanTimer = nil
        if ["scanning", "waitingForBluetooth"].contains(linkState) {
            linkState = "idle"; message = devices.isEmpty ? "没有发现设备，请靠近车辆后重试" : "扫描结束，请核对设备；蓝牙连接不代表钥匙认证"
        }
        publish()
    }
    func connect(id: String) {
        guard ensureContext() else { return }
        guard securityContext.scope != nil else { message = securityContext.summary; publish(); return }
        guard let uuid = UUID(uuidString: id), let device = devices[uuid] else {
            message = "设备已不在扫描结果中，请重新扫描"; publish(); return
        }
        guard central?.state == .poweredOn else { message = "请先开启蓝牙"; publish(); return }
        guard BLEDiscoveryPolicy.canConnect(lastSeen: device.lastSeenTick, now: ProcessInfo.processInfo.systemUptime) else {
            failureCode = "staleDevice"; message = "设备已超过25秒未出现，请重新扫描后连接"; publish(); return
        }
        failureCode = nil
        if disconnectingIDs.contains(uuid) { message = "正在关闭上一条连接，请稍后重试"; publish(); return }
        if let old = selected, old.identifier == uuid, [.connected, .connecting].contains(old.state) { publish(); return }
        stopScan()
        resetInspection()
        if let old = selected { disconnectingIDs.insert(old.identifier); central?.cancelPeripheralConnection(old) }
        selected = device.peripheral; device.peripheral.delegate = self
        linkState = "connecting"; message = "正在建立蓝牙链路，尚未进行钥匙认证"
        central?.connect(device.peripheral, options: nil)
        connectionTimer?.invalidate()
        connectionTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
            guard let self, let peripheral = self.selected, peripheral.state != .connected else { return }
            self.selected = nil
            self.disconnectingIDs.insert(peripheral.identifier)
            self.central?.cancelPeripheralConnection(peripheral)
            self.resetInspection(); self.linkState = "connectionTimeout"; self.failureCode = "connectionTimeout"; self.message = "蓝牙连接超时，请靠近车辆后重新扫描"; self.publish()
        }
        publish()
    }
    func disconnect(reason: String = "已断开蓝牙链路", code: String? = nil, state: String = "idle") {
        connectionTimer?.invalidate(); connectionTimer = nil
        let previous = selected
        selected = nil
        resetInspection()
        if let peripheral = previous { disconnectingIDs.insert(peripheral.identifier); central?.cancelPeripheralConnection(peripheral) }
        linkState = state; message = reason; failureCode = code; publish()
    }
    func suspend() { stopScan(); disconnect(reason: "应用已进入后台，已停止扫描并断开连接", code: "background", state: "suspended") }
    func resume() { _ = ensureContext(); publish() }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard ensureContext() else { return }
        if central.state == .poweredOn && scanRequested { scanNow(); return }
        if central.state != .poweredOn {
            connectionTimer?.invalidate(); connectionTimer = nil
            scanTimer?.invalidate(); scanTimer = nil; scanDeadline = nil
            if central.state == .unauthorized || central.state == .unsupported { scanRequested = false; waitingDeadline = nil }
            if scanRequested && waitingDeadline == nil { waitingDeadline = ProcessInfo.processInfo.systemUptime + 20 }
            resetInspection()
            disconnectingIDs.removeAll()
            selected = nil
            linkState = central.state == .unauthorized ? "unauthorized" : "unavailable"
            failureCode = central.state == .unauthorized ? "bluetoothPermission" : "bluetoothUnavailable"
            message = central.state == .poweredOff ? "系统蓝牙未开启" : central.state == .unauthorized ? "请在系统设置中允许车境使用蓝牙" : "蓝牙暂不可用"
        }
        publish()
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard ensureContext(), scanRequested, central.isScanning, linkState == "scanning" else { return }
        let tick = ProcessInfo.processInfo.systemUptime
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let rawName = (localName ?? peripheral.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let name = String(String.UnicodeScalarView(rawName.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(96)))
        let advertised = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map { $0.uuidString }
        let previous = devices[peripheral.identifier]
        let validSignal = BLEDiscoveryPolicy.signal(RSSI.intValue)
        devices[peripheral.identifier] = Device(peripheral: peripheral, name: name.isEmpty ? (previous?.name ?? "") : name,
            rssi: BLEDiscoveryPolicy.smoothed(RSSI.intValue, previous: previous?.rssi), lastSeen: Date(),
            lastSeenTick: tick, signalTick: validSignal == nil ? previous?.signalTick : tick,
            services: Array(Set(advertised + (previous?.services ?? []))).sorted().prefix(32).map { $0 })
        if devices.count > 80, let oldest = devices.values.min(by: { $0.lastSeenTick < $1.lastSeenTick }) {
            devices.removeValue(forKey: oldest.peripheral.identifier)
        }
        publish(false)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard ensureContext(), peripheral.identifier == selected?.identifier, !disconnectingIDs.contains(peripheral.identifier) else { disconnectingIDs.insert(peripheral.identifier); central.cancelPeripheralConnection(peripheral); return }
        connectionTimer?.invalidate(); connectionTimer = nil
        linkState = "linked"; message = "蓝牙链路已连接，数字钥匙尚未认证"
        peripheral.readRSSI()
        linkState = "discovering"; message = "蓝牙已连接，正在检测车辆服务；尚未认证钥匙"
        resetInspection()
        let identifier = peripheral.identifier
        inspectionTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self, self.linkState == "discovering", self.selected?.identifier == identifier else { return }
            self.inspectionFailed = true; self.failureCode = "serviceTimeout"; self.finishInspection()
        }
        peripheral.discoverServices(nil); publish()
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnectingIDs.remove(peripheral.identifier)
        guard peripheral.identifier == selected?.identifier else { return }
        connectionTimer?.invalidate(); selected = nil
        resetInspection()
        linkState = "failed"; failureCode = "connectionFailed"; message = "蓝牙连接失败，请靠近车辆并重试"; publish()
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnectingIDs.remove(peripheral.identifier)
        guard peripheral.identifier == selected?.identifier else { return }
        connectionTimer?.invalidate(); connectionTimer = nil
        selected = nil; resetInspection(); linkState = "idle"; failureCode = error == nil ? nil : "peerDisconnected"; message = error == nil ? "车辆已断开蓝牙链路" : "蓝牙链路异常断开，请重新扫描"; publish()
    }
    private func resetInspection() {
        inspectionTimer?.invalidate(); inspectionTimer = nil
        handshake.invalidate(); connectionID = nil
        pendingServices.removeAll(); compatibleServices = 0; detectedCharacteristics = []
        inspectionComplete = false; inspectionFailed = false
        let old = transport; transport = nil
        old?.onReady = nil; old?.onMessage = nil; old?.onClosed = nil; old?.close()
    }
    func prepareTransport() {
        guard ensureContext() else { return }
        guard securityContext.scope != nil, let peripheral = selected, peripheral.state == .connected,
              inspectionComplete, !inspectionFailed, compatibleServices == 1, transport == nil else {
            message = "请先连接并检测到兼容的车辆服务"; publish(); return
        }
        inspectionTimer?.invalidate(); inspectionTimer = nil
        let connection = UUID()
        connectionID = connection
        handshake.onState = { [weak self] _ in self?.publish() }
        handshake.onFailure = { [weak self] in self?.disconnect(reason: "钥匙握手已失效，请重新连接", code: "handshakeInvalid", state: "transportFailed") }
        let next = BLETransport(connectedPeripheral: peripheral)
        transport = next; linkState = "pairing"; message = "建立协议传输；如系统提示配对，请核对车辆后确认"
        next.onReady = { [weak self, weak next] in
            guard let self, let next, self.transport === next, self.ensureContext() else { return }
            self.linkState = "transportReady"; self.message = "协议传输已就绪，数字钥匙授权与认证尚未接通"; self.publish()
        }
        next.onMessage = { [weak self, weak next] flags, bytes in
            guard let self, let next, self.transport === next, self.connectionID == connection, self.ensureContext() else { return }
            do {
                // No provider presently calls beginVerified. With no lawful
                // material installed the driver emits no handshake response.
                try self.handshake.receive(flags: flags, bytes: bytes, connection: connection) { flags, response in
                    try next.enqueueMessage(response, flags: flags)
                }
                self.message = self.handshake.phase == "signedTimeRequired"
                    ? "握手结束；尚需服务端校时及认证后初始化"
                    : "收到协议消息；等待本机合法钥匙授权，尚未认证"
                self.publish()
            } catch { self.disconnect(reason: "钥匙握手已失效，请重新连接", code: "handshakeInvalid", state: "transportFailed") }
        }
        next.onClosed = { [weak self, weak next] error in
            guard let self, let next, self.transport === next else { return }
            self.disconnect(reason: "协议传输已停止（" + BLETransport.failureDescription(error) + "），钥匙尚未认证", code: "transportClosed", state: "transportFailed")
        }
        next.start(); publish()
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard ensureContext(), peripheral.identifier == selected?.identifier, linkState == "discovering" else { return }
        guard error == nil, let services = peripheral.services, (1...64).contains(services.count),
              Set(services.map(\.uuid)).count == services.count else { inspectionFailed = true; finishInspection(); return }
        pendingServices = Set(services.map(\.uuid))
        for service in services { peripheral.discoverCharacteristics([CBUUID(string:"FFE1"), CBUUID(string:"FFFD"), CBUUID(string:"FFFE")], for: service) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard ensureContext(), peripheral.identifier == selected?.identifier, linkState == "discovering",
              pendingServices.remove(service.uuid) != nil else { return }
        guard error == nil, let chars = service.characteristics else { inspectionFailed = true; finishInspection(); return }
        do {
            let pairing = chars.filter { $0.uuid == CBUUID(string:"FFE1") && $0.properties.contains(.read) && $0.properties.contains(.notify) }
            let writer = chars.filter { $0.uuid == CBUUID(string:"FFFD") && $0.properties.contains(.writeWithoutResponse) }
            let receiver = chars.filter { $0.uuid == CBUUID(string:"FFFE") && $0.properties.contains(.notify) }
            switch BLEDiscoveryPolicy.serviceShape(pairing: pairing.count, writer: writer.count, receiver: receiver.count) {
            case .complete: compatibleServices += 1
            case .partial: inspectionFailed = true
            case .empty: break
            }
            detectedCharacteristics = Array(Set(detectedCharacteristics + chars.map { $0.uuid.uuidString })).sorted()
        }
        if pendingServices.isEmpty { finishInspection() }
    }
    private func finishInspection() {
        inspectionTimer?.invalidate(); inspectionTimer = nil; pendingServices.removeAll()
        inspectionComplete = !inspectionFailed
        if inspectionFailed { compatibleServices = 0 }
        linkState = "linked"
        if !inspectionComplete || compatibleServices != 1 { failureCode = failureCode ?? "incompatibleServices" }
        message = inspectionComplete && compatibleServices == 1 ? "检测到兼容的车辆服务；钥匙尚未认证" : "已建立蓝牙链路，未确认唯一兼容车辆服务"
        publish()
    }
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        guard peripheral.identifier == selected?.identifier, ensureContext(), error == nil,
              let raw = BLEDiscoveryPolicy.signal(RSSI.intValue), var device = devices[peripheral.identifier] else { return }
        device.rssi = BLEDiscoveryPolicy.smoothed(raw, previous: device.rssi)
        device.signalTick = ProcessInfo.processInfo.systemUptime; devices[peripheral.identifier] = device; publish(false)
    }
}
