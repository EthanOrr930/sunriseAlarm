//
//  AlarmIntents.swift
//  SunriseAlarm
//
//  App Intents for AlarmKit snooze/stop actions
//

import AppIntents
import AlarmKit

/// Intent to snooze the alarm (called from Lock Screen)
struct SnoozeAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Snooze Alarm"
    static var description = IntentDescription("Snooze the sunrise alarm for 10 minutes")
    static var openAppWhenRun = false

    @Parameter(title: "Alarm ID")
    var alarmIdentifier: String?

    init() {}

    init(alarmIdentifier: String) {
        self.alarmIdentifier = alarmIdentifier
    }

    func perform() async throws -> some IntentResult {
        print("SnoozeAlarmIntent: Performing snooze for alarm: \(alarmIdentifier ?? "unknown")")

        // Call AlarmManager to start countdown - this transitions AlarmKit to snooze state
        if let idString = alarmIdentifier, let id = UUID(uuidString: idString) {
            try? AlarmManager.shared.countdown(id: id)
            print("SnoozeAlarmIntent: Called AlarmManager.countdown()")
        }

        // Access main actor isolated properties/methods via MainActor.run
        await MainActor.run {
            let alarmKit = AlarmKitManager.shared
            let bleManager = BLEManager.shared

            // Track snooze start time for syncing with device later
            alarmKit.startSnoozeTracking()
            print("SnoozeAlarmIntent: Started snooze tracking at \(Date())")

            // Try to send snooze command to device via BLE
            if bleManager.connectionState == .connected {
                bleManager.sendCommand(.snooze)
                print("SnoozeAlarmIntent: Sent snooze command to connected device")
            } else {
                // Queue command for when we connect
                bleManager.queueCommand(.snooze)
                print("SnoozeAlarmIntent: BLE not connected, queued snooze command")
            }
        }

        // Wait for BLE to connect - the device should be advertising at alarm time
        for attempt in 1...6 {
            try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
            let isConnected = await MainActor.run { BLEManager.shared.connectionState == .connected }
            if isConnected {
                print("SnoozeAlarmIntent: Connected on attempt \(attempt)")
                break
            }
        }

        // Check final connection state
        let finalConnected = await MainActor.run { BLEManager.shared.connectionState == .connected }
        if !finalConnected {
            print("SnoozeAlarmIntent: Still not connected, command will be sent when app connects")
        }

        return .result()
    }
}

/// Intent to stop the alarm (called from Lock Screen)
struct StopAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Alarm"
    static var description = IntentDescription("Stop the sunrise alarm")
    static var openAppWhenRun = false

    @Parameter(title: "Alarm ID")
    var alarmIdentifier: String?

    init() {}

    init(alarmIdentifier: String) {
        self.alarmIdentifier = alarmIdentifier
    }

    func perform() async throws -> some IntentResult {
        print("StopAlarmIntent: Performing stop for alarm: \(alarmIdentifier ?? "unknown")")

        // Call AlarmManager to stop the alarm - this transitions AlarmKit state
        if let idString = alarmIdentifier, let id = UUID(uuidString: idString) {
            try? AlarmManager.shared.stop(id: id)
            print("StopAlarmIntent: Called AlarmManager.stop()")
        }

        // Access main actor isolated properties/methods via MainActor.run
        await MainActor.run {
            let alarmKit = AlarmKitManager.shared
            let bleManager = BLEManager.shared

            // Mark alarm as stopped (for syncing with device later)
            alarmKit.wasAlarmStopped = true
            alarmKit.isSnoozing = false
            alarmKit.snoozeStartTime = nil
            alarmKit.currentAlarmID = nil
            alarmKit.isAlarmScheduled = false
            print("StopAlarmIntent: Marked alarm as stopped")

            // Try to send stop command to device via BLE
            if bleManager.connectionState == .connected {
                bleManager.sendCommand(.stopAlarm)
                print("StopAlarmIntent: Sent stop command to connected device")
            } else {
                // Queue command for when we connect
                bleManager.queueCommand(.stopAlarm)
                print("StopAlarmIntent: BLE not connected, queued stop command")
            }
        }

        // Wait for BLE to connect - the device should be advertising at alarm time
        for attempt in 1...6 {
            try? await Task.sleep(nanoseconds: 1_000_000_000) // 1 second
            let isConnected = await MainActor.run { BLEManager.shared.connectionState == .connected }
            if isConnected {
                print("StopAlarmIntent: Connected on attempt \(attempt)")
                break
            }
        }

        // Check final connection state
        let finalConnected = await MainActor.run { BLEManager.shared.connectionState == .connected }
        if !finalConnected {
            print("StopAlarmIntent: Still not connected, command will be sent when app connects")
        }

        return .result()
    }
}
