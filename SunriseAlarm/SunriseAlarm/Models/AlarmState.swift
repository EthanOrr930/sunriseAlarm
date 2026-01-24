//
//  AlarmState.swift
//  SunriseAlarm
//
//  Core state management for the sunrise alarm app
//

import SwiftUI
import Combine

// MARK: - Enums

enum AppMode: String, CaseIterable {
    case nightlight
    case alarm
}

enum ConnectionState {
    case disconnected
    case scanning
    case connecting
    case connected
}

enum SunriseDuration: Int, CaseIterable {
    case five = 5
    case ten = 10
    case fifteen = 15
    case twenty = 20
    case thirty = 30

    var displayString: String {
        "\(rawValue) min"
    }

    func next() -> SunriseDuration {
        let allCases = SunriseDuration.allCases
        guard let currentIndex = allCases.firstIndex(of: self) else { return .five }
        let nextIndex = (currentIndex + 1) % allCases.count
        return allCases[nextIndex]
    }
}

enum AlarmTone: Int, CaseIterable {
    case daybreak = 0
    case earlyRiser = 1
    case slowMorning = 2

    var displayName: String {
        switch self {
        case .daybreak: return "Daybreak"
        case .earlyRiser: return "Early Riser"
        case .slowMorning: return "Slow Morning"
        }
    }

    var color: Color {
        switch self {
        case .daybreak: return Color(red: 0.95, green: 0.8, blue: 0.5)   // Warm sunrise gold
        case .earlyRiser: return Color(red: 0.5, green: 0.85, blue: 0.6)  // Fresh green
        case .slowMorning: return Color(red: 0.7, green: 0.75, blue: 0.95) // Calm lavender
        }
    }

    // Track number for ESP32 (sound1.wav - sound3.wav)
    var trackNumber: Int {
        return rawValue + 1
    }

    // Audio file name in app bundle (without extension)
    var audioFileName: String {
        switch self {
        case .daybreak: return "daybreak"
        case .earlyRiser: return "earlyriser"
        case .slowMorning: return "slowmorning"
        }
    }

    // URL to the WAV file in the app bundle
    var audioFileURL: URL? {
        return Bundle.main.url(forResource: audioFileName, withExtension: "wav")
    }

    func next() -> AlarmTone {
        let allCases = AlarmTone.allCases
        guard let currentIndex = allCases.firstIndex(of: self) else { return .daybreak }
        let nextIndex = (currentIndex + 1) % allCases.count
        return allCases[nextIndex]
    }

    func previous() -> AlarmTone {
        let allCases = AlarmTone.allCases
        guard let currentIndex = allCases.firstIndex(of: self) else { return .daybreak }
        let previousIndex = (currentIndex - 1 + allCases.count) % allCases.count
        return allCases[previousIndex]
    }
}

// MARK: - Alarm State

@Observable
class AlarmState {
    // Connection
    var connectionState: ConnectionState = .disconnected
    var deviceBatteryLevel: Int = 85

    // Mode
    var mode: AppMode = .alarm

    // Separate brightness settings (0.0 - 1.0)
    var nightlightBrightness: Double = 0.3   // Brightness when using as nightlight
    var alarmMaxBrightness: Double = 1.0     // Max brightness the sunrise reaches

    // Convenience property - returns the brightness for the current mode
    var currentModeBrightness: Double {
        get {
            mode == .nightlight ? nightlightBrightness : alarmMaxBrightness
        }
        set {
            if mode == .nightlight {
                nightlightBrightness = newValue
            } else {
                alarmMaxBrightness = newValue
            }
        }
    }

    // Alarm settings
    var alarmTime: Date = {
        var components = DateComponents()
        components.hour = 6
        components.minute = 45
        return Calendar.current.date(from: components) ?? Date()
    }()
    var sunriseDuration: SunriseDuration = .fifteen
    var alarmTone: AlarmTone = .daybreak
    var isAlarmEnabled: Bool = true

    // Persistence
    private let defaults = UserDefaults.standard

    init() {
        loadFromDefaults()
    }

    func loadFromDefaults() {
        if let modeString = defaults.string(forKey: "appMode"),
           let mode = AppMode(rawValue: modeString) {
            self.mode = mode
        }

        // Load separate brightness values
        if defaults.object(forKey: "nightlightBrightness") != nil {
            self.nightlightBrightness = defaults.double(forKey: "nightlightBrightness")
        }
        if defaults.object(forKey: "alarmMaxBrightness") != nil {
            self.alarmMaxBrightness = defaults.double(forKey: "alarmMaxBrightness")
        }

        if let alarmTime = defaults.object(forKey: "alarmTime") as? Date {
            self.alarmTime = alarmTime
        }

        if let durationRaw = defaults.object(forKey: "sunriseDuration") as? Int,
           let duration = SunriseDuration(rawValue: durationRaw) {
            self.sunriseDuration = duration
        }

        if let toneRaw = defaults.object(forKey: "alarmTone") as? Int,
           let tone = AlarmTone(rawValue: toneRaw) {
            self.alarmTone = tone
        }

        // Default to enabled if not set
        if defaults.object(forKey: "isAlarmEnabled") != nil {
            self.isAlarmEnabled = defaults.bool(forKey: "isAlarmEnabled")
        } else {
            self.isAlarmEnabled = true
        }
    }

    func saveToDefaults() {
        defaults.set(mode.rawValue, forKey: "appMode")
        defaults.set(nightlightBrightness, forKey: "nightlightBrightness")
        defaults.set(alarmMaxBrightness, forKey: "alarmMaxBrightness")
        defaults.set(alarmTime, forKey: "alarmTime")
        defaults.set(sunriseDuration.rawValue, forKey: "sunriseDuration")
        defaults.set(alarmTone.rawValue, forKey: "alarmTone")
        defaults.set(isAlarmEnabled, forKey: "isAlarmEnabled")
    }

    func cycleSunriseDuration() {
        sunriseDuration = sunriseDuration.next()
        saveToDefaults()
    }

    func setNightlightBrightness(_ value: Double) {
        nightlightBrightness = max(0, min(1, value))
        saveToDefaults()
    }

    func setAlarmMaxBrightness(_ value: Double) {
        alarmMaxBrightness = max(0, min(1, value))
        saveToDefaults()
    }

    func setCurrentModeBrightness(_ value: Double) {
        if mode == .nightlight {
            nightlightBrightness = max(0, min(1, value))
        } else {
            alarmMaxBrightness = max(0, min(1, value))
        }
        saveToDefaults()
    }

    func toggleMode() {
        mode = mode == .alarm ? .nightlight : .alarm
        saveToDefaults()
    }
}
