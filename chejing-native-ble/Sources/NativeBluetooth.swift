import Foundation
import CoreBluetooth

// No key material, authentication commands or arbitrary GATT writes cross this bridge.
final class NativeBluetooth: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    struct Device {
        let peripheral: CBPeripheral
        var name: String
        var rssi: Int
        var lastSeen: Date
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
    private var connectionTimer: Timer?
    private var lastPublish = Date.distantPast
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

    override init() { super.init() }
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
    func snapshot() -> [String: Any] {
        let listed = devices.values.sorted { $0.rssi > $1.rssi }.map { device -> [String: Any] in
            return ["id": device.peripheral.identifier.uuidString,
                    "name": device.name,
                    "rssi": device.rssi,
                    "services": device.services,
                    "connected": selected?.identifier == device.peripheral.identifier && device.peripheral.state == .connected]
        }
        var result: [String: Any] = ["state": linkState, "permission": permission, "radio": radio,
                "scanning": central?.isScanning ?? false, "devices": listed,
                "message": message, "authenticated": false, "digitalKeyReady": false,
                "compatibleGATT": inspectionComplete && !inspectionFailed && compatibleServices == 1, "characteristics": detectedCharacteristics,
                "linkConnected": selected?.state == .connected, "protocolReady": linkState == "transportReady"]
        for (key, value) in securityContext.publicStatus() { result[key] = value }
        result["nativeVersion"] = "0.5.0"
        result["handshakePhase"] = handshake.phase
        result["handshakeCoreImplemented"] = true
        return result
    }
    private func publish(_ force: Bool = true) {
        if !force && Date().timeIntervalSince(lastPublish) < 0.5 { return }
        lastPublish = Date()
        onEvent?(snapshot())
    }
    func setContext(account: String?, vehicle: String?) throws {
        do {
            let changed = try securityContext.update(account: account, vehicle: vehicle)
            if changed { stopScan(); disconnect() }
            publish()
        } catch {
            stopScan(); disconnect(); publish()
            throw error
        }
    }
    func startScan() {
        guard !scanRequested else { publish(); return }
        if selected != nil { disconnect() }
        scanRequested = true
        devices.removeAll()
        let manager = self.manager()
        if manager.state == .poweredOn { scanNow() }
        else { linkState = "waitingForBluetooth"; message = "等待系统蓝牙权限或蓝牙开启"; publish() }
    }
    private func scanNow() {
        scanTimer?.invalidate()
        linkState = "scanning"; message = "正在扫描附近设备，扫描结果不代表车辆钥匙"
        // Discovery only: no pairing, GATT reads, writes or vehicle commands.
        central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        scanTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in self?.stopScan() }
        publish()
    }
    func stopScan() {
        scanRequested = false
        central?.stopScan(); scanTimer?.invalidate(); scanTimer = nil
        if ["scanning", "waitingForBluetooth"].contains(linkState) {
            linkState = "idle"; message = devices.isEmpty ? "没有发现设备，请靠近车辆后重试" : "扫描结束，请核对设备；蓝牙连接不代表钥匙认证"
        }
        publish()
    }
    func connect(id: String) {
        guard securityContext.scope != nil else { message = securityContext.summary; publish(); return }
        guard let uuid = UUID(uuidString: id), let device = devices[uuid] else {
            message = "设备已不在扫描结果中，请重新扫描"; publish(); return
        }
        guard central?.state == .poweredOn else { message = "请先开启蓝牙"; publish(); return }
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
            self.linkState = "connectionTimeout"; self.message = "蓝牙连接超时"; self.publish()
        }
        publish()
    }
    func disconnect() {
        connectionTimer?.invalidate(); connectionTimer = nil
        let previous = selected
        selected = nil
        resetInspection()
        if let peripheral = previous { disconnectingIDs.insert(peripheral.identifier); central?.cancelPeripheralConnection(peripheral) }
        linkState = "idle"; message = "已断开蓝牙链路"; publish()
    }
    func suspend() { stopScan(); disconnect() }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn && scanRequested { scanNow(); return }
        if central.state != .poweredOn {
            connectionTimer?.invalidate(); connectionTimer = nil
            scanTimer?.invalidate(); scanTimer = nil
            resetInspection()
            disconnectingIDs.removeAll()
            selected = nil
            linkState = central.state == .unauthorized ? "unauthorized" : "unavailable"
            message = central.state == .poweredOff ? "系统蓝牙未开启" : central.state == .unauthorized ? "请在系统设置中允许车境使用蓝牙" : "蓝牙暂不可用"
        }
        publish()
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let localName = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        let name = localName ?? peripheral.name ?? "未命名蓝牙设备"
        let advertised = (advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map { $0.uuidString }
        devices[peripheral.identifier] = Device(peripheral: peripheral, name: name, rssi: RSSI.intValue, lastSeen: Date(), services: advertised)
        if devices.count > 80, let oldest = devices.values.min(by: { $0.lastSeen < $1.lastSeen }) {
            devices.removeValue(forKey: oldest.peripheral.identifier)
        }
        publish(false)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard peripheral.identifier == selected?.identifier, !disconnectingIDs.contains(peripheral.identifier) else { disconnectingIDs.insert(peripheral.identifier); central.cancelPeripheralConnection(peripheral); return }
        connectionTimer?.invalidate(); connectionTimer = nil
        linkState = "linked"; message = "蓝牙链路已连接，数字钥匙尚未认证"
        peripheral.readRSSI()
        linkState = "discovering"; message = "蓝牙已连接，正在检测车辆服务；尚未认证钥匙"
        resetInspection()
        let identifier = peripheral.identifier
        inspectionTimer = Timer.scheduledTimer(withTimeInterval: 20, repeats: false) { [weak self] _ in
            guard let self, self.linkState == "discovering", self.selected?.identifier == identifier else { return }
            self.inspectionFailed = true; self.finishInspection()
        }
        peripheral.discoverServices(nil); publish()
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnectingIDs.remove(peripheral.identifier)
        guard peripheral.identifier == selected?.identifier else { return }
        connectionTimer?.invalidate(); selected = nil
        resetInspection()
        linkState = "failed"; message = "蓝牙连接失败，请靠近车辆并重试"; publish()
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnectingIDs.remove(peripheral.identifier)
        guard peripheral.identifier == selected?.identifier else { return }
        selected = nil; resetInspection(); linkState = "idle"; message = "蓝牙连接已断开"; publish()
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
        guard securityContext.scope != nil, let peripheral = selected, peripheral.state == .connected,
              inspectionComplete, !inspectionFailed, compatibleServices == 1, transport == nil else {
            message = "请先连接并检测到兼容的车辆服务"; publish(); return
        }
        inspectionTimer?.invalidate(); inspectionTimer = nil
        let connection = UUID()
        connectionID = connection
        handshake.onState = { [weak self] _ in self?.publish() }
        handshake.onFailure = { [weak self] in self?.disconnect() }
        let next = BLETransport(connectedPeripheral: peripheral)
        transport = next; linkState = "pairing"; message = "建立协议传输；如系统提示配对，请核对车辆后确认"
        next.onReady = { [weak self, weak next] in
            guard let self, let next, self.transport === next else { return }
            self.linkState = "transportReady"; self.message = "协议传输已就绪，数字钥匙授权与认证尚未接通"; self.publish()
        }
        next.onMessage = { [weak self, weak next] flags, bytes in
            guard let self, let next, self.transport === next, self.connectionID == connection else { return }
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
            } catch { self.message = "钥匙握手已失效，请重新连接"; self.disconnect() }
        }
        next.onClosed = { [weak self, weak next] _ in
            guard let self, let next, self.transport === next else { return }
            self.transport = nil; self.message = "协议传输已停止，钥匙尚未认证"
            self.disconnect()
        }
        next.start(); publish()
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard peripheral.identifier == selected?.identifier, linkState == "discovering" else { return }
        guard error == nil, let services = peripheral.services, (1...64).contains(services.count),
              Set(services.map(\.uuid)).count == services.count else { inspectionFailed = true; finishInspection(); return }
        pendingServices = Set(services.map(\.uuid))
        for service in services { peripheral.discoverCharacteristics([CBUUID(string:"FFE1"), CBUUID(string:"FFFD"), CBUUID(string:"FFFE")], for: service) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard peripheral.identifier == selected?.identifier, linkState == "discovering",
              pendingServices.remove(service.uuid) != nil else { return }
        guard error == nil, let chars = service.characteristics else { inspectionFailed = true; finishInspection(); return }
        do {
            let pairing = chars.filter { $0.uuid == CBUUID(string:"FFE1") && $0.properties.contains(.read) && $0.properties.contains(.notify) }
            let writer = chars.filter { $0.uuid == CBUUID(string:"FFFD") && $0.properties.contains(.writeWithoutResponse) }
            let receiver = chars.filter { $0.uuid == CBUUID(string:"FFFE") && $0.properties.contains(.notify) }
            if pairing.count == 1 && writer.count == 1 && receiver.count == 1 { compatibleServices += 1 }
            detectedCharacteristics = Array(Set(detectedCharacteristics + chars.map { $0.uuid.uuidString })).sorted()
        }
        if pendingServices.isEmpty { finishInspection() }
    }
    private func finishInspection() {
        inspectionTimer?.invalidate(); inspectionTimer = nil; pendingServices.removeAll()
        inspectionComplete = !inspectionFailed
        if inspectionFailed { compatibleServices = 0 }
        linkState = "linked"
        message = inspectionComplete && compatibleServices == 1 ? "检测到兼容的车辆服务；钥匙尚未认证" : "已建立蓝牙链路，未确认唯一兼容车辆服务"
        publish()
    }
    func peripheral(_ peripheral: CBPeripheral, didReadRSSI RSSI: NSNumber, error: Error?) {
        if error == nil, var device = devices[peripheral.identifier] {
            device.rssi = RSSI.intValue; devices[peripheral.identifier] = device; publish()
        }
    }
}
