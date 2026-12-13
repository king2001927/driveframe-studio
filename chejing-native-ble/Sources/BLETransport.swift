import Foundation
import CoreBluetooth

// BLE transport with shared GATT selection, pairing gate, subscriptions,
// WWR backpressure, frame delivery and setup/write deadlines.
// Hardware and vehicle interoperability still require device validation.
// Host supplies an already selected, CONNECTED peripheral and owns CBCentralManager.
// Host must forward disconnect events to disconnected(). No credentials/authentication.
// Run all entry points and delegate callbacks on DispatchQueue.main.
public final class BLETransport: NSObject, CBPeripheralDelegate {
    public enum Failure: Error {
        case badState, discovery, pairing, subscription, receive, writeTimeout, setupTimeout
    }
    static func failureDescription(_ error: Error) -> String {
        guard let failure = error as? Failure else { return "蓝牙系统回调异常" }
        switch failure {
        case .badState: return "连接状态已变化"
        case .discovery: return "服务或特征不兼容"
        case .pairing: return "配对特征读取未完成"
        case .subscription: return "通知订阅已停止"
        case .receive: return "收到的数据异常"
        case .writeTimeout: return "传输写入等待超时"
        case .setupTimeout: return "协议初始化超时"
        }
    }
    private enum State { case idle, discovering, pairing, subscribing, ready, closed }
    private static let pairingID = CBUUID(string: "FFE1")
    private static let writerID = CBUUID(string: "FFFD")
    private static let receiverID = CBUUID(string: "FFFE")
    public var onReady: (() -> Void)?
    public var onMessage: ((UInt8, Data) -> Void)?
    public var onClosed: ((Error) -> Void)?
    private let peripheral: CBPeripheral
    private var state = State.idle
    private var remaining: Set<CBUUID> = []
    private var candidates: [(CBCharacteristic, CBCharacteristic, CBCharacteristic)] = []
    private var writer: CBCharacteristic?
    private var receiver: CBCharacteristic?
    private var pairing: CBCharacteristic?
    private var readCompleted = false
    private var subscribed = false
    private var queue = BLEWireWriteQueue()
    private var reassembler = BLEWireReassembler()
    private var setupTimer: Timer?
    private var writeTimer: Timer?
    public init(connectedPeripheral: CBPeripheral) {
        peripheral = connectedPeripheral
        super.init()
    }
    deinit { setupTimer?.invalidate(); writeTimer?.invalidate() }
    private func checkQueue() { dispatchPrecondition(condition: .onQueue(.main)) }
    private func deadline(_ seconds: TimeInterval) {
        setupTimer?.invalidate()
        setupTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            self?.fail(Failure.setupTimeout)
        }
    }
    public func start() {
        checkQueue()
        guard state == .idle, peripheral.state == .connected else { return }
        peripheral.delegate = self
        state = .discovering
        deadline(20) // discovery table at 0x1004b5018, indexed by stage 3.
        peripheral.discoverServices(nil) // 0x1000b9754; no fixed service UUID.
    }
    public func disconnected(_ error: Error? = nil) {
        checkQueue(); fail(error ?? Failure.badState)
    }
    public func close() { checkQueue(); fail(Failure.badState) }
    private func fail(_ error: Error) {
        guard state != .closed else { return }
        state = .closed
        setupTimer?.invalidate(); setupTimer = nil
        writeTimer?.invalidate(); writeTimer = nil
        queue.reset(); reassembler.reset()
        // Host closes physical link, if desired; this class does not own central.
        onClosed?(error)
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        checkQueue()
        guard peripheral === self.peripheral, state == .discovering else { return }
        guard error == nil, let services = peripheral.services,
              (1...64).contains(services.count), Set(services.map(\.uuid)).count == services.count
        else { fail(error ?? Failure.discovery); return }
        remaining = Set(services.map(\.uuid)); candidates.removeAll()
        for service in services {
            peripheral.discoverCharacteristics([Self.pairingID, Self.writerID, Self.receiverID], for: service)
        }
    }
    public func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService,
                           error: Error?) {
        checkQueue()
        guard peripheral === self.peripheral, state == .discovering else { return }
        guard remaining.remove(service.uuid) != nil else { fail(Failure.discovery); return }
        guard error == nil, let characteristics = service.characteristics else {
            fail(error ?? Failure.discovery); return
        }
        let writers = characteristics.filter { $0.uuid == Self.writerID && $0.properties.contains(.writeWithoutResponse) }
        let receivers = characteristics.filter { $0.uuid == Self.receiverID && $0.properties.contains(.notify) }
        let pairings = characteristics.filter {
            $0.uuid == Self.pairingID && $0.properties.contains(.read) && $0.properties.contains(.notify)
        }
        switch BLEDiscoveryPolicy.serviceShape(pairing: pairings.count, writer: writers.count, receiver: receivers.count) {
        case .complete: candidates.append((writers[0], receivers[0], pairings[0]))
        case .partial: fail(Failure.discovery); return
        case .empty: break
        }
        guard remaining.isEmpty else { return }
        guard candidates.count == 1 else { fail(Failure.discovery); return }
        let selected = candidates[0]
        writer = selected.0; receiver = selected.1; pairing = selected.2
        candidates.removeAll(); readCompleted = false; subscribed = false
        state = .pairing; deadline(90)
        // 0x1000b7434 and 0x1000b7478: initiate both; callbacks may arrive either order.
        peripheral.readValue(for: selected.2)
        peripheral.setNotifyValue(true, for: selected.2)
    }
    private func finishPairingRead() {
        guard state == .pairing, readCompleted, subscribed, let receiver else { return }
        state = .subscribing; deadline(15)
        peripheral.setNotifyValue(true, for: receiver)
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                           error: Error?) {
        checkQueue()
        guard peripheral === self.peripheral, state != .closed else { return }
        if state == .ready && (characteristic === receiver || characteristic === pairing) {
            guard error == nil, characteristic.isNotifying else { fail(error ?? Failure.subscription); return }
        }
        if characteristic === pairing, state == .pairing {
            guard error == nil, characteristic.isNotifying else { fail(error ?? Failure.pairing); return }
            subscribed = true; finishPairingRead()
        } else if characteristic === receiver, state == .subscribing {
            guard error == nil, characteristic.isNotifying else { fail(error ?? Failure.subscription); return }
            setupTimer?.invalidate(); setupTimer = nil; state = .ready
            onReady?() // Transport ready only; identity/authentication belongs to the host.
        }
    }
    public func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic,
                           error: Error?) {
        checkQueue()
        guard peripheral === self.peripheral, state != .closed else { return }
        if characteristic === pairing, state == .pairing {
            guard error == nil, let value = characteristic.value, (1...512).contains(value.count)
            else { fail(error ?? Failure.pairing); return }
            // Value is bounded but not interpreted or exposed as a credential.
            readCompleted = true; finishPairingRead(); return
        }
        guard characteristic === receiver, state == .ready else { return }
        guard error == nil, let value = characteristic.value else { fail(error ?? Failure.receive); return }
        do {
            let frame = try BLEWireFrame.decode(value)
            if let message = try reassembler.accept(frame, now: ProcessInfo.processInfo.systemUptime) {
                onMessage?(frame.flags & 0xfc, message)
            }
        } catch { fail(error) }
    }
    public func enqueueMessage(_ message: Data, flags: UInt8) throws {
        checkQueue()
        guard state == .ready, writer != nil else { throw Failure.badState }
        let packets = try BLEWireFrame.encodeMessage(message, flags: flags,
            maximumWriteLength: peripheral.maximumWriteValueLength(for: .withoutResponse))
        try queue.enqueue(packets)
        if writeTimer == nil {
            writeTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in
                self?.fail(Failure.writeTimeout)
            }
        }
        drain()
    }
    private func drain() {
        guard state == .ready, let writer else { return }
        while peripheral.canSendWriteWithoutResponse, let packet = queue.popFirst() {
            peripheral.writeValue(packet, for: writer, type: .withoutResponse)
        }
        if queue.packets.isEmpty { writeTimer?.invalidate(); writeTimer = nil }
    }
    public func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        checkQueue()
        guard peripheral === self.peripheral else { return }; drain()
    }
}
