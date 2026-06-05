//
//  BLEManager.swift
//  SunriseAlarm
//
//  Created by Ethan Orr on 12/27/25.
//

import Foundation
import CoreBluetooth
import Combine

// MARK: - BLE Service UUIDs
// These UUIDs need to match the ESP32-C3 firmware
struct BLEConstants {
    // Main service UUID for SunriseAlarm
    static let serviceUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF0")

    // Characteristic UUIDs
    static let nightlightBrightnessCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF1")
    static let alarmMaxBrightnessCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEFA")
    static let alarmTimeCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF2")
    static let sunriseDurationCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF3")
    static let modeCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF4")
    static let commandCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF5")
    static let batteryCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF6")
    static let timeCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF7")
    static let alarmToneCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF8")
    static let alarmStatusCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEF9")

    // OTA firmware update (must match firmware)
    static let firmwareVersionCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEFB")
    static let otaControlCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEFC")
    static let otaDataCharUUID = CBUUID(string: "12345678-1234-5678-1234-56789ABCDEFD")

    // Device name to scan for
    static let deviceName = "SunriseAlarm"

    // Scan timeout (device broadcasts for 1-10 minutes depending on wake source)
    static let scanTimeout: TimeInterval = 120
}

// MARK: - BLE Commands
enum BLECommand: UInt8 {
    case startSunrise = 0x01
    case stopAlarm = 0x02
    case syncTime = 0x03
    case getBattery = 0x04
    case snooze = 0x07          // Snooze from phone (start fresh 10-min sunrise)
    case cancelSnooze = 0x08    // Cancel pending snooze
    case confirmAlarm = 0x09    // Arm/confirm alarm on device
    case snoozeWithOffset = 0x0A // Snooze with elapsed time (4 bytes: elapsed ms as UInt32)
}

// MARK: - Alarm Status (from device)
enum AlarmStatus: UInt8 {
    case off = 0
    case sunriseInProgress = 1
    case alarmSounding = 2
    case snoozing = 3
}

@Observable
class BLEManager: NSObject {
    // Singleton for use in App Intents
    static let shared = BLEManager()

    // Connection state
    var connectionState: ConnectionState = .disconnected
    var isScanning: Bool = false
    var batteryLevel: Int = 0
    var alarmStatus: AlarmStatus = .off
    var lastError: String?

    // CoreBluetooth objects
    private var centralManager: CBCentralManager?
    var peripheral: CBPeripheral?  // internal: the OTA transport extension writes to it
    private var scanTimer: Timer?

    // Peripheral UUID storage for reconnection
    private let peripheralUUIDKey = "SunriseAlarmPeripheralUUID"
    private var knownPeripheralUUID: UUID? {
        get {
            if let uuidString = UserDefaults.standard.string(forKey: peripheralUUIDKey) {
                return UUID(uuidString: uuidString)
            }
            return nil
        }
        set {
            UserDefaults.standard.set(newValue?.uuidString, forKey: peripheralUUIDKey)
        }
    }

    // Pending commands queue for background operations
    private var pendingCommands: [BLECommand] = []
    private var isProcessingPendingCommands = false

    // Throttling for brightness updates
    private var lastBrightnessUpdate: Date = .distantPast
    private let brightnessThrottleInterval: TimeInterval = 0.05  // 50ms between updates

    // Characteristics
    private var nightlightBrightnessCharacteristic: CBCharacteristic?
    private var alarmMaxBrightnessCharacteristic: CBCharacteristic?
    private var alarmTimeCharacteristic: CBCharacteristic?
    private var sunriseDurationCharacteristic: CBCharacteristic?
    private var modeCharacteristic: CBCharacteristic?
    private var commandCharacteristic: CBCharacteristic?
    private var batteryCharacteristic: CBCharacteristic?
    private var timeCharacteristic: CBCharacteristic?
    private var alarmToneCharacteristic: CBCharacteristic?
    private var alarmStatusCharacteristic: CBCharacteristic?

    // OTA state (transport logic lives in BLEManager+OTA.swift; properties must
    // be non-private so that cross-file extension can reach them).
    var deviceFirmwareVersion: String?
    var otaTransferProgress: Double = 0
    var firmwareVersionCharacteristic: CBCharacteristic?
    var otaControlCharacteristic: CBCharacteristic?
    var otaDataCharacteristic: CBCharacteristic?
    var otaChunkSize: Int = 180
    var otaControlContinuation: CheckedContinuation<UInt8, Error>?
    var otaWriteReadyContinuation: CheckedContinuation<Void, Never>?
    var otaVersionContinuation: CheckedContinuation<String, Error>?

    // Callbacks
    var onConnectionStateChanged: ((ConnectionState) -> Void)?
    var onBatteryLevelReceived: ((Int) -> Void)?
    var onAlarmStatusChanged: ((AlarmStatus) -> Void)?
    var onReadyToSync: (() -> Void)?
    var onFirmwareVersionReceived: ((String) -> Void)?

    // Flag to track if we want to be scanning
    private var wantsToScan: Bool = false

    // State restoration identifier for background BLE
    private static let restoreIdentifier = "com.sweetstart.BLECentralManager"

    override init() {
        super.init()
        // Initialize with state restoration for background operation
        centralManager = CBCentralManager(
            delegate: self,
            queue: nil,
            options: [
                CBCentralManagerOptionRestoreIdentifierKey: BLEManager.restoreIdentifier,
                CBCentralManagerOptionShowPowerAlertKey: true
            ]
        )
    }

    // MARK: - Public Methods

    func startScanning() {
        wantsToScan = true

        guard centralManager?.state == .poweredOn else {
            connectionState = .scanning
            lastError = nil
            return
        }

        connectionState = .scanning
        isScanning = true

        centralManager?.scanForPeripherals(
            withServices: [BLEConstants.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )

        scanTimer?.invalidate()
        scanTimer = Timer.scheduledTimer(withTimeInterval: BLEConstants.scanTimeout, repeats: true) { [weak self] _ in
            self?.restartScanning()
        }
    }

    private func restartScanning() {
        guard wantsToScan, centralManager?.state == .poweredOn else { return }

        centralManager?.stopScan()
        centralManager?.scanForPeripherals(
            withServices: [BLEConstants.serviceUUID],
            options: [CBCentralManagerScanOptionAllowDuplicatesKey: false]
        )
    }

    func stopScanning() {
        wantsToScan = false
        centralManager?.stopScan()
        isScanning = false
        scanTimer?.invalidate()
        scanTimer = nil

        if connectionState == .scanning {
            connectionState = .disconnected
        }
    }

    func disconnect() {
        if let peripheral = peripheral {
            centralManager?.cancelPeripheralConnection(peripheral)
        }
        resetConnection()
    }

    // MARK: - Write Methods

    func setNightlightBrightness(_ brightness: Double) {
        guard let characteristic = nightlightBrightnessCharacteristic else { return }

        let now = Date()
        guard now.timeIntervalSince(lastBrightnessUpdate) >= brightnessThrottleInterval else { return }
        lastBrightnessUpdate = now

        let value = UInt8(brightness * 255)
        let data = Data([value])
        peripheral?.writeValue(data, for: characteristic, type: .withoutResponse)
    }

    func setAlarmMaxBrightness(_ brightness: Double) {
        guard let characteristic = alarmMaxBrightnessCharacteristic else { return }

        let value = UInt8(brightness * 255)
        let data = Data([value])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    func setBrightnessForMode(_ brightness: Double, mode: AppMode) {
        if mode == .nightlight {
            setNightlightBrightness(brightness)
        } else {
            setAlarmMaxBrightness(brightness)
        }
    }

    func setAlarmTime(_ date: Date) {
        guard let characteristic = alarmTimeCharacteristic else { return }
        let calendar = Calendar.current
        let hour = UInt8(calendar.component(.hour, from: date))
        let minute = UInt8(calendar.component(.minute, from: date))
        let data = Data([hour, minute])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    func setSunriseDuration(_ duration: SunriseDuration) {
        guard let characteristic = sunriseDurationCharacteristic else { return }
        let data = Data([UInt8(duration.rawValue)])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    func setAlarmTone(_ tone: AlarmTone) {
        guard let characteristic = alarmToneCharacteristic else { return }
        let data = Data([UInt8(tone.rawValue)])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    func setMode(_ mode: AppMode) {
        guard let characteristic = modeCharacteristic else { return }
        let value: UInt8 = mode == .alarm ? 0x01 : 0x00
        let data = Data([value])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    func sendCommand(_ command: BLECommand) {
        guard let characteristic = commandCharacteristic else {
            print("BLE: Command characteristic not available")
            return
        }
        let data = Data([command.rawValue])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    /// Send snooze command with elapsed time offset (for syncing mid-snooze)
    func sendSnoozeWithOffset(elapsedMs: UInt32) {
        guard let characteristic = commandCharacteristic else {
            print("BLE: Command characteristic not available")
            return
        }
        // Command byte + 4 bytes for elapsed ms (little endian)
        var data = Data([BLECommand.snoozeWithOffset.rawValue])
        var elapsed = elapsedMs
        data.append(contentsOf: withUnsafeBytes(of: &elapsed) { Array($0) })
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
        print("BLE: Sent snooze with offset: \(elapsedMs) ms")
    }

    /// Queue a command and attempt to send it (reconnecting if needed)
    /// Used for background operations like snooze/stop from Lock Screen
    func queueCommand(_ command: BLECommand) {
        print("BLE: Queueing command: \(command)")
        pendingCommands.append(command)

        if connectionState == .connected && commandCharacteristic != nil {
            processPendingCommands()
        } else {
            attemptReconnection()
        }
    }

    /// Attempt to reconnect to a known peripheral
    func attemptReconnection() {
        guard centralManager?.state == .poweredOn else {
            print("BLE: Bluetooth not ready, will retry when powered on")
            return
        }

        guard connectionState != .connected && connectionState != .connecting else {
            print("BLE: Already connected or connecting")
            // If already connected, try to process pending commands
            if connectionState == .connected {
                processPendingCommands()
            }
            return
        }

        // Try to find already-connected peripherals with our service first
        if let connectedPeripherals = centralManager?.retrieveConnectedPeripherals(withServices: [BLEConstants.serviceUUID]),
           let connectedPeripheral = connectedPeripherals.first {
            print("BLE: Found already-connected peripheral")
            self.peripheral = connectedPeripheral
            connectedPeripheral.delegate = self
            connectionState = .connecting
            centralManager?.connect(connectedPeripheral, options: nil)
            return
        }

        // Start scanning - the device should be advertising during sunrise/alarm
        print("BLE: Starting scan for device reconnection")
        startScanning()
    }

    /// Process any pending commands
    private func processPendingCommands() {
        guard !isProcessingPendingCommands else { return }
        guard connectionState == .connected, commandCharacteristic != nil else { return }

        isProcessingPendingCommands = true

        while !pendingCommands.isEmpty {
            let command = pendingCommands.removeFirst()
            print("BLE: Processing pending command: \(command)")
            sendCommand(command)
        }

        isProcessingPendingCommands = false
    }

    func syncTime() {
        guard let characteristic = timeCharacteristic else { return }
        let now = Date()
        let calendar = Calendar.current
        let hour = UInt8(calendar.component(.hour, from: now))
        let minute = UInt8(calendar.component(.minute, from: now))
        let second = UInt8(calendar.component(.second, from: now))
        let data = Data([hour, minute, second])
        peripheral?.writeValue(data, for: characteristic, type: .withResponse)
    }

    func requestBatteryLevel() {
        guard let characteristic = batteryCharacteristic else { return }
        peripheral?.readValue(for: characteristic)
    }

    func syncAllSettings(from state: AlarmState) {
        // Only sync mode, brightness, and time on connection
        // Alarm settings (time, duration, tone) are ONLY sent when user confirms alarm
        setMode(state.mode)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            self?.setNightlightBrightness(state.nightlightBrightness)
            self?.setAlarmMaxBrightness(state.alarmMaxBrightness)
            self?.syncTime()
            self?.requestBatteryLevel()
        }
    }

    // MARK: - Private Methods

    private func resetConnection() {
        peripheral = nil
        nightlightBrightnessCharacteristic = nil
        alarmMaxBrightnessCharacteristic = nil
        alarmTimeCharacteristic = nil
        sunriseDurationCharacteristic = nil
        modeCharacteristic = nil
        commandCharacteristic = nil
        batteryCharacteristic = nil
        timeCharacteristic = nil
        alarmToneCharacteristic = nil
        alarmStatusCharacteristic = nil
        firmwareVersionCharacteristic = nil
        otaControlCharacteristic = nil
        otaDataCharacteristic = nil
        // Fail any in-flight OTA wait so the transfer task doesn't hang on a
        // dropped link. (An OTA-triggered reboot resolves its ack BEFORE the
        // disconnect, so this only fires on an unexpected drop.)
        otaControlContinuation?.resume(throwing: OTAError.disconnected)
        otaControlContinuation = nil
        otaWriteReadyContinuation?.resume()
        otaWriteReadyContinuation = nil
        alarmStatus = .off
        connectionState = .disconnected
    }
}

// MARK: - CBCentralManagerDelegate
extension BLEManager: CBCentralManagerDelegate {

    // MARK: - State Restoration (for background BLE)

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        // Called when app is relaunched by the system for BLE events
        print("BLE: Restoring state from background")

        // Restore any peripherals we were connected to
        if let peripherals = dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] {
            for peripheral in peripherals {
                print("BLE: Restoring peripheral: \(peripheral.identifier)")
                self.peripheral = peripheral
                peripheral.delegate = self

                // If we were connected, discover services
                if peripheral.state == .connected {
                    connectionState = .connected
                    peripheral.discoverServices([BLEConstants.serviceUUID])
                } else if peripheral.state == .connecting {
                    connectionState = .connecting
                }
            }
        }

        // Restore scan services if we were scanning
        if let scanServices = dict[CBCentralManagerRestoredStateScanServicesKey] as? [CBUUID] {
            print("BLE: Was scanning for services: \(scanServices)")
            wantsToScan = true
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if wantsToScan {
                startScanning()
            } else if !pendingCommands.isEmpty {
                // We have pending commands, try to reconnect
                attemptReconnection()
            }
        case .poweredOff:
            lastError = "Bluetooth is turned off"
            resetConnection()
        case .unauthorized:
            lastError = "Bluetooth permission denied"
        case .unsupported:
            lastError = "Bluetooth not supported on this device"
        default:
            break
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        stopScanning()
        self.peripheral = peripheral
        peripheral.delegate = self
        // Save peripheral UUID for future reconnection
        knownPeripheralUUID = peripheral.identifier
        connectionState = .connecting
        central.connect(peripheral, options: nil)
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        connectionState = .connected
        peripheral.discoverServices([BLEConstants.serviceUUID])
        onConnectionStateChanged?(.connected)

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.syncTime()
            self?.requestBatteryLevel()
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        lastError = error?.localizedDescription ?? "Failed to connect"
        resetConnection()
        onConnectionStateChanged?(.disconnected)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        resetConnection()
        onConnectionStateChanged?(.disconnected)
    }
}

// MARK: - CBPeripheralDelegate
extension BLEManager: CBPeripheralDelegate {
    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil else {
            lastError = error?.localizedDescription
            return
        }

        guard let services = peripheral.services else { return }

        for service in services {
            if service.uuid == BLEConstants.serviceUUID {
                peripheral.discoverCharacteristics(nil, for: service)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil else {
            lastError = error?.localizedDescription
            return
        }

        guard let characteristics = service.characteristics else { return }

        for characteristic in characteristics {
            switch characteristic.uuid {
            case BLEConstants.nightlightBrightnessCharUUID:
                nightlightBrightnessCharacteristic = characteristic
            case BLEConstants.alarmMaxBrightnessCharUUID:
                alarmMaxBrightnessCharacteristic = characteristic
            case BLEConstants.alarmTimeCharUUID:
                alarmTimeCharacteristic = characteristic
            case BLEConstants.sunriseDurationCharUUID:
                sunriseDurationCharacteristic = characteristic
            case BLEConstants.modeCharUUID:
                modeCharacteristic = characteristic
            case BLEConstants.commandCharUUID:
                commandCharacteristic = characteristic
            case BLEConstants.batteryCharUUID:
                batteryCharacteristic = characteristic
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            case BLEConstants.timeCharUUID:
                timeCharacteristic = characteristic
            case BLEConstants.alarmToneCharUUID:
                alarmToneCharacteristic = characteristic
            case BLEConstants.alarmStatusCharUUID:
                alarmStatusCharacteristic = characteristic
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
                peripheral.readValue(for: characteristic)
            case BLEConstants.firmwareVersionCharUUID:
                firmwareVersionCharacteristic = characteristic
                peripheral.readValue(for: characteristic)
            case BLEConstants.otaControlCharUUID:
                otaControlCharacteristic = characteristic
                if characteristic.properties.contains(.notify) {
                    peripheral.setNotifyValue(true, for: characteristic)
                }
            case BLEConstants.otaDataCharUUID:
                otaDataCharacteristic = characteristic
                otaChunkSize = max(20, peripheral.maximumWriteValueLength(for: .withoutResponse))
            default:
                break
            }
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.onReadyToSync?()
            // Process any pending commands from background operations
            self?.processPendingCommands()
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value else { return }

        if characteristic.uuid == BLEConstants.batteryCharUUID {
            if let firstByte = data.first {
                batteryLevel = Int(firstByte)
                onBatteryLevelReceived?(batteryLevel)
            }
        } else if characteristic.uuid == BLEConstants.alarmStatusCharUUID {
            if let firstByte = data.first, let status = AlarmStatus(rawValue: firstByte) {
                alarmStatus = status
                onAlarmStatusChanged?(status)
            }
        } else if characteristic.uuid == BLEConstants.firmwareVersionCharUUID {
            if let version = String(data: data, encoding: .utf8), !version.isEmpty {
                deviceFirmwareVersion = version
                onFirmwareVersionReceived?(version)
                otaVersionContinuation?.resume(returning: version)
                otaVersionContinuation = nil
            }
        } else if characteristic.uuid == BLEConstants.otaControlCharUUID {
            handleOTAControlNotification(data)  // defined in BLEManager+OTA.swift
        }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        // Resume the OTA writer when CoreBluetooth's outbound buffer drains.
        otaWriteReadyContinuation?.resume()
        otaWriteReadyContinuation = nil
    }
}
