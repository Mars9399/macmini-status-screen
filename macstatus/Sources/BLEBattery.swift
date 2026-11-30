import CoreBluetooth
import Foundation

/// Reads the standard BLE battery service (0x180F / 0x2A19). This is the level
/// System Settings shows for devices that do not publish it in the Bluetooth report.
final class BLEBattery: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = BLEBattery()

    private let battery = CBUUID(string: "180F")
    private let level = CBUUID(string: "2A19")
    private var central: CBCentralManager?
    private var peripherals: [UUID: CBPeripheral] = [:]
    private let lock = NSLock()
    private var stored: [String: Int] = [:]

    var levels: [String: Int] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func start() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .global(qos: .utility))
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        guard central.state == .poweredOn else { return }
        let found = central.retrieveConnectedPeripherals(withServices: [battery])
        for peripheral in found {
            peripherals[peripheral.identifier] = peripheral
            peripheral.delegate = self
            central.connect(peripheral, options: nil)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        peripheral.discoverServices([battery])
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        peripheral.services?.filter { $0.uuid == battery }.forEach {
            peripheral.discoverCharacteristics([level], for: $0)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        service.characteristics?.filter { $0.uuid == level }.forEach {
            peripheral.readValue(for: $0)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard characteristic.uuid == level, let byte = characteristic.value?.first else { return }
        let name = peripheral.name ?? "外设"
        lock.lock()
        stored[name] = Int(byte)
        lock.unlock()
    }
}
