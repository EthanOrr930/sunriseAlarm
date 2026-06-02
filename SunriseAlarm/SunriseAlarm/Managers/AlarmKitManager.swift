//
//  AlarmKitManager.swift
//  SunriseAlarm
//
//  Manages AlarmKit scheduling for iOS 26+
//

import Foundation
import AlarmKit
import ActivityKit
import SwiftUI
import AppIntents

@Observable
class AlarmKitManager {
    static let shared = AlarmKitManager()

    // Authorization state
    var isAuthorized: Bool = false
    var authorizationError: String?

    // Current alarm state (persisted)
    var currentAlarmID: UUID? {
        didSet {
            // Persist to UserDefaults
            if let id = currentAlarmID {
                UserDefaults.standard.set(id.uuidString, forKey: "AlarmKitCurrentAlarmID")
            } else {
                UserDefaults.standard.removeObject(forKey: "AlarmKitCurrentAlarmID")
            }
        }
    }
    var currentTone: AlarmTone = .daybreak
    var isAlarmScheduled: Bool = false

    // Snooze state tracking (persisted)
    var isSnoozing: Bool = false {
        didSet {
            UserDefaults.standard.set(isSnoozing, forKey: "AlarmKitIsSnoozing")
        }
    }
    var snoozeStartTime: Date? {
        didSet {
            UserDefaults.standard.set(snoozeStartTime?.timeIntervalSince1970, forKey: "AlarmKitSnoozeStartTime")
        }
    }
    var wasAlarmStopped: Bool = false {
        didSet {
            UserDefaults.standard.set(wasAlarmStopped, forKey: "AlarmKitWasAlarmStopped")
        }
    }

    private let alarmManager = AlarmManager.shared

    private init() {
        // Restore persisted alarm ID
        if let idString = UserDefaults.standard.string(forKey: "AlarmKitCurrentAlarmID"),
           let id = UUID(uuidString: idString) {
            currentAlarmID = id
            isAlarmScheduled = true
            print("AlarmKit: Restored alarm ID \(id)")
        }

        // Restore snooze state
        isSnoozing = UserDefaults.standard.bool(forKey: "AlarmKitIsSnoozing")
        if let snoozeTime = UserDefaults.standard.object(forKey: "AlarmKitSnoozeStartTime") as? TimeInterval {
            snoozeStartTime = Date(timeIntervalSince1970: snoozeTime)
        }
        wasAlarmStopped = UserDefaults.standard.bool(forKey: "AlarmKitWasAlarmStopped")

        if isSnoozing {
            print("AlarmKit: Restored snooze state, started at \(snoozeStartTime?.description ?? "unknown")")
        }
        if wasAlarmStopped {
            print("AlarmKit: Restored stopped state")
        }
    }

    // MARK: - Authorization

    func requestAuthorization() async {
        do {
            let state = try await alarmManager.requestAuthorization()
            await MainActor.run {
                isAuthorized = (state == .authorized)
                if !isAuthorized {
                    authorizationError = "Alarm permission denied"
                }
            }
        } catch {
            await MainActor.run {
                isAuthorized = false
                authorizationError = error.localizedDescription
            }
        }
    }

    func checkAuthorization() async -> Bool {
        do {
            let state = try await alarmManager.requestAuthorization()
            return state == .authorized
        } catch {
            return false
        }
    }

    // MARK: - Alarm Scheduling

    /// Schedule an alarm for the given time with the specified tone
    func scheduleAlarm(at time: Date, tone: AlarmTone) async throws {
        // Cancel any existing alarm first
        await cancelAlarm()

        // Create new alarm ID
        let id = UUID()

        // Calculate the next occurrence of this alarm time (today or tomorrow)
        let nextAlarmTime = calculateNextAlarmTime(from: time)
        print("AlarmKit: Scheduling for \(nextAlarmTime) (original: \(time))")

        // Create schedule for the alarm time
        let schedule = Alarm.Schedule.fixed(nextAlarmTime)

        // Create buttons
        let stopButton = AlarmButton(
            text: "Stop",
            textColor: .white,
            systemImageName: "stop.fill"
        )

        let snoozeButton = AlarmButton(
            text: "Snooze",
            textColor: .white,
            systemImageName: "moon.zzz.fill"
        )

        // Create alert presentation
        let alertPresentation = AlarmPresentation.Alert(
            title: "Sunrise Alarm",
            stopButton: stopButton,
            secondaryButton: snoozeButton,
            secondaryButtonBehavior: .countdown
        )

        // Create countdown presentation (shown during snooze)
        let countdownPresentation = AlarmPresentation.Countdown(
            title: "Snoozing"
        )

        // Create sound from the tone's audio file (include .wav extension)
        let sound = AlertConfiguration.AlertSound.named("\(tone.audioFileName).wav")

        // Create metadata for the Live Activity (includes ID for widget button intents)
        let metadata = SunriseAlarmMetadata(
            alarmID: id.uuidString,
            alarmTime: time,
            toneName: tone.displayName
        )

        // Create attributes with both alert and countdown presentations
        let attributes = AlarmAttributes<SunriseAlarmMetadata>(
            presentation: AlarmPresentation(alert: alertPresentation, countdown: countdownPresentation),
            metadata: metadata,
            tintColor: tone.color
        )

        // Create countdown duration for snooze (10 minutes)
        let countdownDuration = Alarm.CountdownDuration(
            preAlert: nil,
            postAlert: TimeInterval(10 * 60)
        )

        // Create intents for stop and snooze buttons
        let stopIntent = StopAlarmIntent(alarmIdentifier: id.uuidString)
        let snoozeIntent = SnoozeAlarmIntent(alarmIdentifier: id.uuidString)

        // Create configuration with intents
        let config = AlarmManager.AlarmConfiguration<SunriseAlarmMetadata>(
            countdownDuration: countdownDuration,
            schedule: schedule,
            attributes: attributes,
            stopIntent: stopIntent,
            secondaryIntent: snoozeIntent,
            sound: sound
        )

        // Schedule the alarm
        _ = try await alarmManager.schedule(id: id, configuration: config)

        await MainActor.run {
            currentAlarmID = id
            currentTone = tone
            isAlarmScheduled = true
        }

        print("AlarmKit: Scheduled alarm for \(time) with tone \(tone.displayName)")
    }

    /// Schedule a snooze alarm (10 minutes from now)
    func scheduleSnooze() async throws {
        let snoozeTime = Date().addingTimeInterval(10 * 60) // 10 minutes
        try await scheduleAlarm(at: snoozeTime, tone: currentTone)
        print("AlarmKit: Scheduled snooze for 10 minutes")
    }

    /// Cancel the current alarm
    func cancelAlarm() async {
        if let id = currentAlarmID {
            do {
                try alarmManager.cancel(id: id)
                print("AlarmKit: Cancelled alarm \(id)")
            } catch {
                print("AlarmKit: Failed to cancel alarm: \(error)")
            }
        }

        await MainActor.run {
            currentAlarmID = nil
            isAlarmScheduled = false
        }
    }

    /// Stop the currently firing alarm
    func stopAlarm() async {
        if let id = currentAlarmID {
            do {
                try alarmManager.stop(id: id)
                print("AlarmKit: Stopped alarm \(id)")
            } catch {
                print("AlarmKit: Failed to stop alarm: \(error)")
            }
        }

        await MainActor.run {
            currentAlarmID = nil
            isAlarmScheduled = false
            isSnoozing = false
            snoozeStartTime = nil
            wasAlarmStopped = true
        }
    }

    /// Mark that snooze has started (called when user taps snooze)
    func startSnoozeTracking() {
        isSnoozing = true
        snoozeStartTime = Date()
        wasAlarmStopped = false
        print("AlarmKit: Snooze tracking started")
    }

    /// Get elapsed snooze time in milliseconds (for syncing with device)
    func getSnoozeElapsedMs() -> UInt32 {
        guard isSnoozing, let startTime = snoozeStartTime else { return 0 }
        let elapsed = Date().timeIntervalSince(startTime)
        return UInt32(elapsed * 1000)
    }

    /// Reset alarm stopped state (called after syncing with device)
    func clearStoppedState() {
        wasAlarmStopped = false
    }

    // MARK: - Helpers

    /// Calculate the next occurrence of an alarm time (today if not passed, tomorrow if passed)
    private func calculateNextAlarmTime(from time: Date) -> Date {
        let calendar = Calendar.current
        let now = Date()

        // Extract hour and minute from the input time
        let hour = calendar.component(.hour, from: time)
        let minute = calendar.component(.minute, from: time)

        // Create today's occurrence of this time
        var components = calendar.dateComponents([.year, .month, .day], from: now)
        components.hour = hour
        components.minute = minute
        components.second = 0

        guard let todayAlarm = calendar.date(from: components) else {
            return time
        }

        // If today's time has already passed, schedule for tomorrow
        if todayAlarm <= now {
            guard let tomorrowAlarm = calendar.date(byAdding: .day, value: 1, to: todayAlarm) else {
                return time
            }
            return tomorrowAlarm
        }

        return todayAlarm
    }
}
