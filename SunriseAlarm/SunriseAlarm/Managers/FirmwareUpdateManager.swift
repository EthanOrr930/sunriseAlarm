//
//  FirmwareUpdateManager.swift
//  SunriseAlarm
//
//  Owns the firmware-update lifecycle: fetch the release manifest over HTTP,
//  download + verify the image, then drive the BLE OTA transport. It never
//  touches CoreBluetooth directly (that is BLEManager's job, reached through
//  the FirmwareOTATransport protocol).
//

import Foundation
import CryptoKit

// MARK: - Release manifest (version.json shape published by CI)

struct FirmwareManifest: Decodable {
    let version: String
    let firmwareUrl: URL
    let md5: String
    let notes: String?
}

// MARK: - Update lifecycle phases

enum OTAPhase: Equatable {
    case idle, checking, downloading, transferring, verifying, confirming, done, failed
}

@Observable
@MainActor
final class FirmwareUpdateManager {
    // Published UI state
    var otaPhase: OTAPhase = .idle
    var updateAvailable: Bool = false
    var latestVersion: String?
    var releaseNotes: String?
    var downloadProgress: Double = 0
    var transferProgress: Double = 0
    var lastError: String?

    private let transport: FirmwareOTATransport
    private let manifestURL = URL(string:
        "https://github.com/EthanOrr930/sunriseAlarm/releases/latest/download/version.json")!

    private var manifest: FirmwareManifest?
    private var updateTask: Task<Void, Never>?

    init(transport: FirmwareOTATransport) {
        self.transport = transport
    }

    // MARK: - Check

    func checkForUpdate(currentVersion: String?) async {
        otaPhase = .checking
        do {
            let (data, _) = try await URLSession.shared.data(from: manifestURL)
            let m = try JSONDecoder().decode(FirmwareManifest.self, from: data)
            manifest = m
            latestVersion = m.version
            releaseNotes = m.notes
            updateAvailable = Self.isNewer(m.version, than: currentVersion)
        } catch {
            // A failed check is non-fatal - just surface it and stay idle.
            lastError = "Update check failed: \(error.localizedDescription)"
        }
        otaPhase = .idle
    }

    // MARK: - Update

    func startUpdate() {
        guard updateTask == nil else { return }
        updateTask = Task { [weak self] in
            await self?.runUpdate()
            self?.updateTask = nil
        }
    }

    func cancel() {
        updateTask?.cancel()
        updateTask = nil
        transport.abortOTA()
        otaPhase = .failed
        lastError = "Update cancelled."
    }

    private func runUpdate() async {
        guard let manifest else {
            fail("No firmware information available.")
            return
        }
        do {
            let data = try await downloadAndVerify(manifest)

            otaPhase = .transferring
            transferProgress = 0
            try await transport.beginOTA(totalSize: data.count, md5: Self.bytes(fromHex: manifest.md5))
            try await transport.sendFirmware(data) { [weak self] fraction in
                Task { @MainActor in self?.transferProgress = fraction }
            }

            otaPhase = .verifying
            try await transport.endOTA()

            otaPhase = .confirming
            let newVersion = try await transport.reconnectAndReadVersion(timeout: 90)
            guard newVersion == manifest.version else {
                // Wrong version booted - do NOT confirm; the device auto-rolls back.
                fail("Device reported \(newVersion), expected \(manifest.version). Rolling back.")
                return
            }
            try await transport.confirmHealthy()

            otaPhase = .done
            updateAvailable = false
        } catch is CancellationError {
            fail("Update cancelled.")
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func downloadAndVerify(_ manifest: FirmwareManifest) async throws -> Data {
        otaPhase = .downloading
        downloadProgress = 0
        let (data, _) = try await URLSession.shared.data(from: manifest.firmwareUrl)
        downloadProgress = 1

        let digest = Insecure.MD5.hash(data: data)
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        guard hex.caseInsensitiveCompare(manifest.md5) == .orderedSame else {
            throw OTAError.deviceError(0xD5)  // download corrupt; never sent to device
        }
        return data
    }

    private func fail(_ message: String) {
        lastError = message
        otaPhase = .failed
    }

    // MARK: - Helpers

    /// Numeric-component semver compare; treats a missing current version as "older".
    static func isNewer(_ candidate: String, than current: String?) -> Bool {
        guard let current else { return true }
        let a = numericComponents(candidate)
        let b = numericComponents(current)
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    private static func numericComponents(_ version: String) -> [Int] {
        // "v1.2.10-dev" -> [1, 2, 10]
        let core = version.split(separator: "-").first.map(String.init) ?? version
        return core.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    }

    static func bytes(fromHex hex: String) -> Data {
        var data = Data(capacity: hex.count / 2)
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            if let byte = UInt8(hex[index..<next], radix: 16) { data.append(byte) }
            index = next
        }
        return data
    }
}
