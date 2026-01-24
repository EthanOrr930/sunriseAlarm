//
//  SunriseAlarmLiveActivityWidgetLiveActivity.swift
//  SunriseAlarmLiveActivityWidget
//
//  AlarmKit Live Activity for Lock Screen and Dynamic Island
//

import ActivityKit
import WidgetKit
import SwiftUI
import AlarmKit
import AppIntents

// MARK: - Sunrise Theme Colors (Widget)

enum SunriseWidgetColors {
    static let sunYellow = Color(red: 1.0, green: 0.85, blue: 0.4)
    static let sunOrange = Color(red: 1.0, green: 0.6, blue: 0.3)
    static let clockOrange = Color(red: 1.0, green: 0.58, blue: 0.0)
    static let softPeach = Color(red: 1.0, green: 0.85, blue: 0.8)
    static let warmCoral = Color(red: 1.0, green: 0.45, blue: 0.4)

    // Night/Snooze colors
    static let nightIndigo = Color(red: 0.35, green: 0.30, blue: 0.60)
    static let sleepyPurple = Color(red: 0.55, green: 0.45, blue: 0.75)
    static let deepPurple = Color(red: 0.25, green: 0.20, blue: 0.45)

    // Gradients
    static let sunriseGradient = LinearGradient(
        colors: [sunYellow, sunOrange, warmCoral],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let snoozeGradient = LinearGradient(
        colors: [nightIndigo, sleepyPurple],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    // Subtle sunrise accent for snooze state
    static let snoozeAccentGradient = LinearGradient(
        colors: [sleepyPurple, sunOrange.opacity(0.6)],
        startPoint: .leading,
        endPoint: .trailing
    )
}

// MARK: - Alarm Metadata

struct SunriseAlarmMetadata: AlarmMetadata {
    var alarmID: String
    var alarmTime: Date
    var toneName: String

    init(alarmID: String, alarmTime: Date, toneName: String) {
        self.alarmID = alarmID
        self.alarmTime = alarmTime
        self.toneName = toneName
    }
}

// MARK: - App Intents for Alarm Actions

struct StopAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Stop Alarm"
    static var description: IntentDescription = IntentDescription("Stops the current alarm")
    static var openAppWhenRun = false

    @Parameter(title: "Alarm Identifier")
    var alarmIdentifier: String?

    init() {}

    init(alarmIdentifier: String) {
        self.alarmIdentifier = alarmIdentifier
    }

    func perform() async throws -> some IntentResult {
        // Call AlarmManager to stop the alarm - this transitions the AlarmKit state
        if let idString = alarmIdentifier, let id = UUID(uuidString: idString) {
            try? AlarmManager.shared.stop(id: id)
        }
        return .result()
    }
}

struct SnoozeAlarmIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Snooze Alarm"
    static var description: IntentDescription = IntentDescription("Snoozes the alarm for 10 minutes")
    static var openAppWhenRun = false

    @Parameter(title: "Alarm Identifier")
    var alarmIdentifier: String?

    init() {}

    init(alarmIdentifier: String) {
        self.alarmIdentifier = alarmIdentifier
    }

    func perform() async throws -> some IntentResult {
        // Call AlarmManager to start countdown - this transitions to snooze state
        if let idString = alarmIdentifier, let id = UUID(uuidString: idString) {
            try? AlarmManager.shared.countdown(id: id)
        }
        return .result()
    }
}

// MARK: - AlarmKit Live Activity Widget

struct SunriseAlarmLiveActivityWidgetLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<SunriseAlarmMetadata>.self) { context in
            // Lock Screen presentation
            if let metadata = context.attributes.metadata {
                LockScreenAlarmView(
                    metadata: metadata,
                    presentationState: context.state
                )
            }
        } dynamicIsland: { context in
            let metadata = context.attributes.metadata
            let mode = context.state.mode

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: dynamicIslandIcon(for: mode))
                            .foregroundStyle(dynamicIslandIconGradient(for: mode))
                        Text(dynamicIslandTitle(for: mode))
                            .font(.headline)
                            .foregroundColor(.white)
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    dynamicIslandTrailing(for: mode, metadata: metadata)
                }
                DynamicIslandExpandedRegion(.center) {
                    HStack(spacing: 4) {
                        Image(systemName: "music.note")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.6))
                        Text(metadata?.toneName ?? "Alarm")
                            .font(.subheadline)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    dynamicIslandButtons(for: mode, metadata: metadata)
                }
            } compactLeading: {
                Image(systemName: dynamicIslandIcon(for: mode))
                    .foregroundStyle(dynamicIslandIconGradient(for: mode))
            } compactTrailing: {
                compactTrailingView(for: mode, metadata: metadata)
            } minimal: {
                Image(systemName: dynamicIslandIcon(for: mode))
                    .foregroundStyle(dynamicIslandIconGradient(for: mode))
            }
        }
    }

    // MARK: - Dynamic Island Helpers

    private func dynamicIslandIcon(for mode: AlarmPresentationState.Mode) -> String {
        switch mode {
        case .countdown:
            return "moon.zzz.fill"
        case .alert:
            return "sunrise.fill"
        case .paused:
            return "pause.circle.fill"
        @unknown default:
            return "sunrise.fill"
        }
    }

    private func dynamicIslandIconGradient(for mode: AlarmPresentationState.Mode) -> LinearGradient {
        switch mode {
        case .countdown:
            return SunriseWidgetColors.snoozeGradient
        case .alert:
            return SunriseWidgetColors.sunriseGradient
        case .paused:
            return LinearGradient(colors: [.gray], startPoint: .top, endPoint: .bottom)
        @unknown default:
            return SunriseWidgetColors.sunriseGradient
        }
    }

    private func dynamicIslandTitle(for mode: AlarmPresentationState.Mode) -> String {
        switch mode {
        case .countdown:
            return "Snoozing"
        case .alert:
            return "Wake Up"
        case .paused:
            return "Paused"
        @unknown default:
            return "Alarm"
        }
    }

    @ViewBuilder
    private func dynamicIslandTrailing(for mode: AlarmPresentationState.Mode, metadata: SunriseAlarmMetadata?) -> some View {
        switch mode {
        case .countdown(let countdown):
            Text(countdown.fireDate, style: .timer)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(SunriseWidgetColors.snoozeGradient)
                .monospacedDigit()
        case .alert:
            Text(metadata?.alarmTime ?? Date(), style: .time)
                .font(.system(size: 17, weight: .semibold, design: .rounded))
                .foregroundStyle(SunriseWidgetColors.sunriseGradient)
        case .paused:
            Text("Paused")
                .font(.headline)
                .foregroundColor(.secondary)
        @unknown default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func dynamicIslandButtons(for mode: AlarmPresentationState.Mode, metadata: SunriseAlarmMetadata?) -> some View {
        let alarmID = metadata?.alarmID ?? ""

        switch mode {
        case .countdown:
            Button(intent: StopAlarmIntent(alarmIdentifier: alarmID)) {
                Label("Stop Alarm", systemImage: "stop.fill")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(SunriseWidgetColors.warmCoral)
        case .alert:
            HStack(spacing: 16) {
                Button(intent: SnoozeAlarmIntent(alarmIdentifier: alarmID)) {
                    Label("Snooze", systemImage: "moon.zzz.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(SunriseWidgetColors.sleepyPurple)

                Button(intent: StopAlarmIntent(alarmIdentifier: alarmID)) {
                    Label("Stop", systemImage: "stop.fill")
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .tint(SunriseWidgetColors.clockOrange)
            }
        case .paused:
            Button(intent: StopAlarmIntent(alarmIdentifier: alarmID)) {
                Label("Resume", systemImage: "play.fill")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(SunriseWidgetColors.clockOrange)
        @unknown default:
            EmptyView()
        }
    }

    @ViewBuilder
    private func compactTrailingView(for mode: AlarmPresentationState.Mode, metadata: SunriseAlarmMetadata?) -> some View {
        switch mode {
        case .countdown(let countdown):
            Text(countdown.fireDate, style: .timer)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(SunriseWidgetColors.snoozeGradient)
                .monospacedDigit()
        case .alert:
            Text(metadata?.alarmTime ?? Date(), style: .time)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(SunriseWidgetColors.sunriseGradient)
        default:
            Text("--:--")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}

// MARK: - Lock Screen View

struct LockScreenAlarmView: View {
    let metadata: SunriseAlarmMetadata
    let presentationState: AlarmPresentationState

    var body: some View {
        switch presentationState.mode {
        case .countdown(let countdown):
            snoozeCountdownView(countdown: countdown)
        case .alert:
            alertingView
        case .paused:
            pausedView
        @unknown default:
            alertingView
        }
    }

    // MARK: - Snooze Countdown View (matches Alert layout style)

    private func snoozeCountdownView(countdown: AlarmPresentationState.Mode.Countdown) -> some View {
        VStack(spacing: 12) {
            // Header row - matches alert layout
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(SunriseWidgetColors.sleepyPurple)

                    Text("Snoozing")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                }

                Spacer()

                // Countdown timer in top right (like the time in alert view)
                Text(countdown.fireDate, style: .timer)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(SunriseWidgetColors.sleepyPurple)
                    .monospacedDigit()
                    .contentTransition(.numericText(countsDown: true))
            }

            // Tone info - same as alert
            HStack(spacing: 5) {
                Image(systemName: "music.note")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(metadata.toneName)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)

                Spacer()
            }

            // Single wide Stop button
            Button(intent: StopAlarmIntent(alarmIdentifier: metadata.alarmID)) {
                Text("Stop")
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(SunriseWidgetColors.warmCoral)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(SunriseWidgetColors.deepPurple.opacity(0.2))
    }

    // MARK: - Alerting View

    private var alertingView: some View {
        VStack(spacing: 12) {
            // Header row with sunrise icon and time
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "sunrise.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(SunriseWidgetColors.sunriseGradient)

                    Text("Wake Up")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                }

                Spacer()

                Text(metadata.alarmTime, style: .time)
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(SunriseWidgetColors.sunriseGradient)
            }

            // Tone info
            HStack(spacing: 5) {
                Image(systemName: "music.note")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)

                Text(metadata.toneName)
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)

                Spacer()
            }

            // Action buttons
            HStack(spacing: 10) {
                Button(intent: SnoozeAlarmIntent(alarmIdentifier: metadata.alarmID)) {
                    HStack(spacing: 5) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.system(size: 14, weight: .medium))
                        Text("Snooze")
                    }
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
                .tint(SunriseWidgetColors.sleepyPurple)

                Button(intent: StopAlarmIntent(alarmIdentifier: metadata.alarmID)) {
                    Text("Stop")
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(SunriseWidgetColors.clockOrange)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(SunriseWidgetColors.sunOrange.opacity(0.15))
    }

    // MARK: - Paused View

    private var pausedView: some View {
        VStack(spacing: 12) {
            HStack(alignment: .center) {
                HStack(spacing: 6) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)

                    Text("Paused")
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                }

                Spacer()
            }

            Text("Tap to continue your morning")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(intent: StopAlarmIntent(alarmIdentifier: metadata.alarmID)) {
                HStack(spacing: 5) {
                    Image(systemName: "play.fill")
                        .font(.system(size: 14, weight: .medium))
                    Text("Resume")
                }
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(SunriseWidgetColors.clockOrange)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .activityBackgroundTint(Color.gray.opacity(0.1))
    }
}
