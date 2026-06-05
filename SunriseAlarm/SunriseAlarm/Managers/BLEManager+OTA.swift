//
//  BLEManager+OTA.swift
//  SunriseAlarm
//
//  BLE-relay OTA transport: streams a firmware image to the ESP32 over BLE with
//  device-driven flow control, then drives the post-reboot rollback handshake.
//  The BLE core (discovery, notification routing) lives in BLEManager.swift; this
//  file owns only the OTA wire protocol.
//

import Foundation
import CoreBluetooth

// MARK: - Errors

enum OTAError: LocalizedError {
    case notReady
    case timeout
    case disconnected
    case cancelled
    case deviceError(UInt8)
    case unexpectedAck(UInt8)

    var errorDescription: String? {
        switch self {
        case .notReady:            return "Device is not ready for an update."
        case .timeout:             return "The device stopped responding."
        case .disconnected:        return "The connection dropped during the update."
        case .cancelled:           return "Update cancelled."
        case .deviceError(let c):  return "The device rejected the update (code \(c))."
        case .unexpectedAck(let s): return "Unexpected response from device (0x\(String(s, radix: 16)))."
        }
    }
}

// MARK: - Wire protocol (must match firmware)

private enum OTAOpcode {
    // phone -> device (control writes)
    static let begin: UInt8 = 0x01
    static let end: UInt8 = 0x02
    static let abort: UInt8 = 0x03
    static let confirmHealthy: UInt8 = 0x04
    // device -> phone (control notifications)
    static let ackBegin: UInt8 = 0x10
    static let ackProgress: UInt8 = 0x11
    static let ackEnd: UInt8 = 0x12
    static let ackConfirm: UInt8 = 0x13
    static let err: UInt8 = 0x1E
}

private enum OTAConfig {
    /// Bytes between device progress-acks. Must match firmware OTA_ACK_INTERVAL.
    static let ackInterval = 3072
    static let ackTimeout: Double = 20
    static let endTimeout: Double = 30
}

// MARK: - Transport boundary (consumed by FirmwareUpdateManager)

protocol FirmwareOTATransport: AnyObject {
    var deviceFirmwareVersion: String? { get }
    var otaTransferProgress: Double { get }
    func beginOTA(totalSize: Int, md5: Data) async throws
    func sendFirmware(_ data: Data, progress: @escaping (Double) -> Void) async throws
    func endOTA() async throws
    func reconnectAndReadVersion(timeout: Double) async throws -> String
    func confirmHealthy() async throws
    func abortOTA()
}

extension BLEManager: FirmwareOTATransport {

    // Routed here from didUpdateValueFor (on the CoreBluetooth/main queue).
    func handleOTAControlNotification(_ data: Data) {
        guard let status = data.first, let cont = otaControlContinuation else { return }
        otaControlContinuation = nil
        if status == OTAOpcode.err {
            let code = data.count > 1 ? data[1] : 0
            cont.resume(throwing: OTAError.deviceError(code))
        } else {
            cont.resume(returning: status)
        }
    }

    func beginOTA(totalSize: Int, md5: Data) async throws {
        guard let device = self.peripheral, let ctrl = otaControlCharacteristic else { throw OTAError.notReady }
        otaTransferProgress = 0

        var payload = Data([OTAOpcode.begin])
        var size = UInt32(totalSize).littleEndian
        payload.append(contentsOf: withUnsafeBytes(of: &size) { Array($0) })
        payload.append(md5.prefix(16))

        device.writeValue(payload, for: ctrl, type: .withResponse)
        let status = try await waitForControlAck(timeout: OTAConfig.ackTimeout)
        guard status == OTAOpcode.ackBegin else { throw OTAError.unexpectedAck(status) }
    }

    func sendFirmware(_ data: Data, progress: @escaping (Double) -> Void) async throws {
        guard let device = self.peripheral, let dataChar = otaDataCharacteristic else { throw OTAError.notReady }
        let total = data.count
        var offset = 0

        // Stop-and-wait per window: send one ack-interval worth of chunks, then
        // wait for the device's progress-ack (its receive buffer is the bottleneck).
        while offset < total {
            let windowEnd = min(offset + OTAConfig.ackInterval, total)
            while offset < windowEnd {
                await waitUntilReadyToWrite()
                let end = min(offset + otaChunkSize, windowEnd)
                device.writeValue(data.subdata(in: offset..<end), for: dataChar, type: .withoutResponse)
                offset = end
            }
            let status = try await waitForControlAck(timeout: OTAConfig.ackTimeout)
            guard status == OTAOpcode.ackProgress else { throw OTAError.unexpectedAck(status) }
            let fraction = Double(offset) / Double(total)
            otaTransferProgress = fraction
            progress(fraction)
        }
    }

    func endOTA() async throws {
        guard let device = self.peripheral, let ctrl = otaControlCharacteristic else { throw OTAError.notReady }
        device.writeValue(Data([OTAOpcode.end]), for: ctrl, type: .withResponse)
        let status = try await waitForControlAck(timeout: OTAConfig.endTimeout)
        guard status == OTAOpcode.ackEnd else { throw OTAError.unexpectedAck(status) }
        // Device now reboots into the new image; the disconnect is expected.
    }

    // After the OTA reboot the new image advertises itself; reconnect and read
    // its version characteristic. Returning a version proves the new firmware
    // booted far enough to run BLE (the health signal for confirmHealthy()).
    func reconnectAndReadVersion(timeout: Double) async throws -> String {
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, let cont = self.otaVersionContinuation else { return }
            self.otaVersionContinuation = nil
            cont.resume(throwing: OTAError.timeout)
        }
        defer { timeoutTask.cancel() }

        // Drop the stale link (the device is rebooting) so attemptReconnection
        // doesn't see it as still-connected and skip the rescan.
        if connectionState == .connected || connectionState == .connecting {
            disconnect()
        }
        deviceFirmwareVersion = nil

        // Give the device time to reboot + start advertising, then scan. Scanning
        // persists, so it still catches the device if it comes up later.
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        startScanning()

        return try await withCheckedThrowingContinuation { cont in
            otaVersionContinuation = cont
        }
    }

    func confirmHealthy() async throws {
        guard let device = self.peripheral, let ctrl = otaControlCharacteristic else { throw OTAError.notReady }
        device.writeValue(Data([OTAOpcode.confirmHealthy]), for: ctrl, type: .withResponse)
        let status = try await waitForControlAck(timeout: OTAConfig.ackTimeout)
        guard status == OTAOpcode.ackConfirm else { throw OTAError.unexpectedAck(status) }
    }

    func abortOTA() {
        if let device = self.peripheral, let ctrl = otaControlCharacteristic {
            device.writeValue(Data([OTAOpcode.abort]), for: ctrl, type: .withResponse)
        }
        otaControlContinuation?.resume(throwing: OTAError.cancelled)
        otaControlContinuation = nil
    }

    // MARK: - Flow-control primitives

    private func waitForControlAck(timeout: Double) async throws -> UInt8 {
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard let self, let cont = self.otaControlContinuation else { return }
            self.otaControlContinuation = nil
            cont.resume(throwing: OTAError.timeout)
        }
        defer { timeoutTask.cancel() }
        return try await withCheckedThrowingContinuation { cont in
            otaControlContinuation = cont
        }
    }

    private func waitUntilReadyToWrite() async {
        guard let device = self.peripheral else { return }
        if device.canSendWriteWithoutResponse { return }
        await withCheckedContinuation { cont in
            otaWriteReadyContinuation = cont
        }
    }
}
