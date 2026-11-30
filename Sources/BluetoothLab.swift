import Foundation
import CoreBluetooth
import SwiftUI

struct BudCandidate: Identifiable {
    let id: UUID
    let peripheral: CBPeripheral
    let name: String
    let rssi: Int
}
final class BluetoothLab: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published private(set) var candidates: [BudCandidate] = []
    @Published private(set) var status = "Bluetooth inicializando"
    @Published private(set) var scanning = false
    @Published private(set) var connected = false
    @Published private(set) var ready = false
    @Published private(set) var battery: Int?
    @Published private(set) var log: [String] = []
    @Published private(set) var probing = false
    private var manager: CBCentralManager!
    private var active: CBPeripheral?
    private var tx: CBCharacteristic?
    private var rx: CBCharacteristic?
    private var decoder = RCSPDecoder()
    private var timeout: DispatchWorkItem?
    private var scanTimeout: DispatchWorkItem?
    private var sequence: UInt8 = 0
    private var expected: UInt8?
    private var authRequired = false
    private let control = CBUUID(string: "AF00")
    private let batteryService = CBUUID(string: "180F")
    private let batteryLevel = CBUUID(string: "2A19")
    override init() {
        super.init()
        manager = CBCentralManager(delegate: self, queue: .main)
    }
    private func note(_ message: String) {
        log.append("\(ISO8601DateFormatter().string(from: Date())) | \(message)")
        if log.count > 500 { log.removeFirst(log.count - 500) }
    }
    var export: String { "BloomBuds Lab 0.1.0-alpha.1\n" + log.joined(separator: "\n") }
    func clearLog() { log.removeAll() }
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn { status = "Bluetooth listo" }
        else {
            stopScan(); resetSession(); active = nil
            switch central.state {
            case .poweredOff: status = "Activa Bluetooth"
            case .unauthorized: status = "Permite Bluetooth en Ajustes"
            case .unsupported: status = "Bluetooth no compatible"
            default: status = "Bluetooth no disponible"
            }
        }
        note(status)
    }
    func scan() {
        guard manager.state == .poweredOn, active == nil else { return }
        stopScan(); candidates = []; scanning = true; status = "Buscando audífonos…"
        manager.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        for p in manager.retrieveConnectedPeripherals(withServices: [control]) {
            add(p, name: p.name ?? "Dispositivo AF00", rssi: 0)
        }
        note("Escaneo iniciado (nombre Redmi/Xiaomi/Buds o servicio AF00)")
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.scanning, self.active == nil else { return }
            self.stopScan(); self.status = "Búsqueda terminada"
        }
        scanTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
    }
    func stopScan() { scanTimeout?.cancel(); scanTimeout = nil; manager?.stopScan(); scanning = false }
    private func add(_ p: CBPeripheral, name: String, rssi: Int) {
        if let i = candidates.firstIndex(where: { $0.id == p.identifier }) {
            candidates[i] = BudCandidate(id: p.identifier, peripheral: p, name: name, rssi: rssi)
        } else {
            candidates.append(BudCandidate(id: p.identifier, peripheral: p, name: name, rssi: rssi))
        }
    }
    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? "Sin nombre"
        let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
        let lower = name.lowercased()
        guard lower.contains("redmi") || lower.contains("xiaomi") || lower.contains("buds") || services.contains(control) else { return }
        add(peripheral, name: name, rssi: RSSI.intValue)
    }
    func connect(_ item: BudCandidate) {
        guard active == nil, manager.state == .poweredOn else { return }
        stopScan(); resetSession(); active = item.peripheral; item.peripheral.delegate = self
        status = "Conectando…"; note("Conexión BLE solicitada")
        manager.connect(item.peripheral, options: nil)
        scheduleTimeout(seconds: 15) { [weak self] in self?.status = "Tiempo de conexión agotado"; self?.disconnect() }
    }
    func disconnect() {
        guard let p = active else { return }
        resetSession(); status = "Desconectando…"; manager.cancelPeripheralConnection(p)
    }
    private func resetSession() {
        timeout?.cancel(); timeout = nil; ready = false; connected = false; probing = false
        tx = nil; rx = nil; expected = nil; decoder = RCSPDecoder(); battery = nil; authRequired = false
    }
    private func scheduleTimeout(seconds: Double, action: @escaping () -> Void) {
        timeout?.cancel(); let work = DispatchWorkItem(block: action); timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard active === peripheral else { return }
        timeout?.cancel(); connected = true; status = "Descubriendo servicios…"; note("BLE conectado")
        peripheral.discoverServices(nil)
        scheduleTimeout(seconds: 12) { [weak self] in
            guard let self, !self.ready else { return }; self.note("Descubrimiento GATT sin canal listo")
        }
    }
    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard active === peripheral else { return }; resetSession(); active = nil
        status = "No se pudo conectar"; note("Conexión fallida: \(error?.localizedDescription ?? "sin detalle")")
    }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard active === peripheral else { return }; resetSession(); active = nil
        status = "Desconectado"; note("BLE desconectado: \(error?.localizedDescription ?? "normal")")
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard active === peripheral, connected else { return }
        if let error { note("Error GATT: \(error.localizedDescription)"); status = "Error de servicios"; return }
        let services = peripheral.services ?? []
        note("Servicios: " + services.map { $0.uuid.uuidString }.joined(separator: ", "))
        if !services.contains(where: { $0.uuid == control }) { status = "AF00 no encontrado" }
        for service in services { peripheral.discoverCharacteristics(nil, for: service) }
    }
    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard active === peripheral, connected else { return }
        if let error { note("Error características: \(error.localizedDescription)"); return }
        let chars = service.characteristics ?? []
        for c in chars { note("GATT \(service.uuid.uuidString)/\(c.uuid.uuidString) flags=\(c.properties.rawValue)") }
        if service.uuid == batteryService, let c = chars.first(where: { $0.uuid == batteryLevel }) {
            if c.properties.contains(.read) { peripheral.readValue(for: c) }
            if c.properties.contains(.notify) { peripheral.setNotifyValue(true, for: c) }
        }
        guard service.uuid == control else { return }
        for pair in [("AF07", "AF08"), ("AF05", "AF06")] {
            guard let w = chars.first(where: { $0.uuid == CBUUID(string: pair.0) }),
                  let n = chars.first(where: { $0.uuid == CBUUID(string: pair.1) }),
                  w.properties.contains(.write) || w.properties.contains(.writeWithoutResponse),
                  n.properties.contains(.notify) || n.properties.contains(.indicate) else { continue }
            tx = w; rx = n; peripheral.setNotifyValue(true, for: n); return
        }
        status = "Canal de control no compatible"; note(status)
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        guard active === peripheral, characteristic === rx else { return }
        timeout?.cancel()
        ready = characteristic.isNotifying && error == nil && !authRequired
        status = ready ? "Canal de control listo" : "Notificaciones no disponibles"
        note(status)
    }
    func probe() {
        guard ready, !probing, !authRequired, let p = active, let tx else { return }
        let data = RCSPFrame.targetInfo(sequence: sequence)
        let type: CBCharacteristicWriteType = tx.properties.contains(.write) ? .withResponse : .withoutResponse
        guard data.count <= p.maximumWriteValueLength(for: type), type == .withResponse || p.canSendWriteWithoutResponse else { note("Canal ocupado o MTU insuficiente"); return }
        expected = sequence; sequence &+= 1; probing = true
        note("TX consulta GET_TARGET_INFO 0x02 (solo lectura)")
        p.writeValue(data, for: tx, type: type)
        scheduleTimeout(seconds: 5) { [weak self] in self?.probing = false; self?.expected = nil; self?.note("Sin respuesta; posible autenticación o protocolo distinto") }
    }
    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard active === peripheral, characteristic === tx, let error else { return }
        timeout?.cancel(); expected = nil; probing = false; note("Error de envío: \(error.localizedDescription)")
    }
    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard active === peripheral, connected, error == nil, let data = characteristic.value else { return }
        if characteristic.uuid == batteryLevel, characteristic.service?.uuid == batteryService, let value = data.first, value <= 100 {
            battery = Int(value); note("Batería estándar: \(value)%"); return
        }
        guard characteristic === rx else { return }
        for frame in decoder.feed(data) {
            note(String(format: "RX RCSP op=%02X flags=%02X bytes=%d", frame.opcode, frame.flags, frame.payload.count))
            if frame.opcode == 0x50 || frame.opcode == 0x51 {
                authRequired = true; ready = false; probing = false; expected = nil; timeout?.cancel()
                status = "Autenticación requerida"; note("Sesión detenida: autenticación aún no implementada")
            } else if frame.opcode == 0x02, frame.flags & 0x80 == 0, frame.payload.count >= 2, frame.payload[1] == expected {
                timeout?.cancel(); probing = false; expected = nil
                note("Respuesta a consulta: estado \(frame.payload[0]) (0 = éxito)")
            }
        }
    }
}
