//
//  ContentView.swift
//  SunriseAlarm
//
//  Root view that manages connection state and navigation
//

import SwiftUI

struct ContentView: View {
    @State private var alarmState = AlarmState()
    private var bleManager = BLEManager.shared  // Use shared instance for widget/intent compatibility
    @State private var firmwareManager = FirmwareUpdateManager(transport: BLEManager.shared)
    @State private var isConnected = false
    @State private var debugModeActive = false

    var body: some View {
        Group {
            if isConnected || debugModeActive {
                MainView(alarmState: alarmState, bleManager: bleManager, firmwareManager: firmwareManager, isDebugMode: debugModeActive)
                    .transition(.opacity)
            } else {
                ConnectionView(
                    alarmState: alarmState,
                    bleManager: bleManager,
                    onConnected: {
                        withAnimation(.easeInOut(duration: 0.4)) {
                            isConnected = true
                        }
                    },
                    onDebugSkip: {
                        withAnimation(.easeInOut(duration: 0.4)) {
                            debugModeActive = true
                        }
                    }
                )
                .transition(.opacity)
            }
        }
        .onAppear {
            setupBLECallbacks()

            // Check if already connected (e.g., from widget/intent connection)
            if bleManager.connectionState == .connected {
                isConnected = true
            }
        }
        .onChange(of: bleManager.connectionState) { _, newState in
            // If we lose connection and aren't in debug mode, go back to connection screen
            if newState == .disconnected && isConnected && !debugModeActive {
                withAnimation(.easeInOut(duration: 0.3)) {
                    isConnected = false
                }
            }
            // If we reconnect while in debug mode, update the connected state
            if newState == .connected {
                isConnected = true
            }
        }
    }

    // MARK: - BLE Callbacks Setup

    private func setupBLECallbacks() {
        let alarmKit = AlarmKitManager.shared

        // Battery level callback
        bleManager.onBatteryLevelReceived = { level in
            alarmState.deviceBatteryLevel = level
        }

        // Firmware version received - check for an available OTA update (only
        // when not already mid-update, so the post-reboot version read doesn't
        // kick off a redundant check).
        bleManager.onFirmwareVersionReceived = { [firmwareManager] version in
            Task { @MainActor in
                guard firmwareManager.otaPhase == .idle else { return }
                await firmwareManager.checkForUpdate(currentVersion: version)
            }
        }

        // Ready to sync - device just connected, sync alarm settings
        bleManager.onReadyToSync = { [alarmState] in
            print("BLE: Ready to sync - syncing settings to device")

            // Sync basic settings (mode, brightness, time)
            bleManager.syncAllSettings(from: alarmState)

            // If alarm is enabled, send alarm settings and confirm
            if alarmState.mode == .alarm && alarmState.isAlarmEnabled {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    bleManager.setAlarmTime(alarmState.alarmTime)
                    bleManager.setSunriseDuration(alarmState.sunriseDuration)
                    bleManager.setAlarmTone(alarmState.alarmTone)
                }

                // Confirm/arm the alarm on device
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    bleManager.sendCommand(.confirmAlarm)
                    print("BLE: Alarm confirmed on device")
                }
            }

            // If we were snoozing, sync the snooze state to device
            if alarmKit.isSnoozing {
                let elapsedMs = alarmKit.getSnoozeElapsedMs()
                print("BLE: Syncing snooze state with offset: \(elapsedMs) ms")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    bleManager.sendSnoozeWithOffset(elapsedMs: elapsedMs)
                }
            }

            // If alarm was stopped while device was disconnected, tell device to stop
            if alarmKit.wasAlarmStopped {
                print("BLE: Alarm was stopped, syncing stop to device")
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    bleManager.sendCommand(.stopAlarm)
                    alarmKit.clearStoppedState()
                }
            }
        }

        // Alarm status changed - device is reporting its state
        bleManager.onAlarmStatusChanged = { status in
            print("BLE: Device alarm status changed to: \(status)")

            switch status {
            case .alarmSounding:
                // Device alarm is sounding - could trigger local notification if needed
                print("BLE: Device alarm is sounding")
            case .snoozing:
                // Device is in snooze mode
                print("BLE: Device is snoozing")
            case .sunriseInProgress:
                // Sunrise is ramping up
                print("BLE: Device sunrise in progress")
            case .off:
                // Alarm stopped
                print("BLE: Device alarm is off")
            }
        }
    }
}

#Preview("Connection Screen") {
    ContentView()
}

#Preview("Main Screen - Debug Mode") {
    let alarmState = AlarmState()
    let ble = BLEManager.shared

    MainView(alarmState: alarmState, bleManager: ble, firmwareManager: FirmwareUpdateManager(transport: ble))
}
