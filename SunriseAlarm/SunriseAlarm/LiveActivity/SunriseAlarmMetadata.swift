//
//  SunriseAlarmMetadata.swift
//  SunriseAlarm
//
//  Metadata for AlarmKit Live Activity
//

import Foundation
import AlarmKit

/// Metadata passed to the Live Activity for alarm display
struct SunriseAlarmMetadata: AlarmMetadata {
    /// The alarm's unique identifier (for widget button intents)
    var alarmID: String

    /// The scheduled alarm time
    var alarmTime: Date

    /// Display name of the alarm tone
    var toneName: String

    init(alarmID: String, alarmTime: Date, toneName: String) {
        self.alarmID = alarmID
        self.alarmTime = alarmTime
        self.toneName = toneName
    }
}
