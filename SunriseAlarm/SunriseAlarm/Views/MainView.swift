//
//  MainView.swift
//  SunriseAlarm
//
//  Sweet Start - Native Clock-inspired alarm configuration
//

import SwiftUI
import Combine
import AlarmKit

struct MainView: View {
    @Bindable var alarmState: AlarmState
    var bleManager: BLEManager
    var firmwareManager: FirmwareUpdateManager
    var isDebugMode: Bool = false
    private let alarmKitManager = AlarmKitManager.shared

    // Time display update
    @State private var currentTime: Date = Date()
    private let timeTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    // Edit sheet state
    @State private var showEditSheet = false
    @State private var showToneSheet = false
    @State private var showFirmwareSheet = false

    // Computed time factor (0-1 representing time of day)
    private var timeOfDayFactor: Double {
        let time = alarmState.mode == .nightlight ? currentTime : alarmState.alarmTime
        let calendar = Calendar.current
        let hour = calendar.component(.hour, from: time)
        let minute = calendar.component(.minute, from: time)
        return (Double(hour) + Double(minute) / 60.0) / 24.0
    }

    var body: some View {
        ZStack {
            // Beautiful sky background
            BackgroundView(brightness: alarmState.currentModeBrightness, timeOfDay: timeOfDayFactor)

            // Clouds layer
            CloudsView(timeOfDay: timeOfDayFactor)

            // Main content
            VStack(spacing: 0) {
                // Top bar
                TopBarView(
                    alarmState: alarmState,
                    bleManager: bleManager,
                    firmwareManager: firmwareManager,
                    isDebugMode: isDebugMode,
                    onTapFirmware: { showFirmwareSheet = true }
                )
                .padding(.top, 8)

                Spacer()

                // Main alarm card
                AlarmCardView(
                    alarmState: alarmState,
                    bleManager: bleManager,
                    alarmKitManager: alarmKitManager,
                    onEditTime: { showEditSheet = true },
                    onEditTone: { showToneSheet = true }
                )
                .padding(.horizontal, 20)

                Spacer()

                // Bottom status
                BottomStatusView(
                    isAlarmScheduled: alarmKitManager.isAlarmScheduled,
                    sunriseDuration: alarmState.sunriseDuration
                )
                .padding(.bottom, 40)
            }
        }
        .onReceive(timeTimer) { _ in
            currentTime = Date()
        }
        .onAppear {
            setupBLECallbacks()
            bleManager.startScanning()

            Task {
                await alarmKitManager.requestAuthorization()
            }
        }
        .onChange(of: bleManager.batteryLevel) { _, newLevel in
            alarmState.deviceBatteryLevel = newLevel
        }
        .sheet(isPresented: $showEditSheet) {
            AlarmEditSheet(
                alarmState: alarmState,
                bleManager: bleManager,
                alarmKitManager: alarmKitManager
            )
        }
        .sheet(isPresented: $showToneSheet) {
            TonePickerSheet(
                selectedTone: $alarmState.alarmTone,
                onConfirm: {
                    alarmState.saveToDefaults()
                    bleManager.setAlarmTone(alarmState.alarmTone)
                }
            )
        }
        .sheet(isPresented: $showFirmwareSheet) {
            FirmwareUpdateSheet(
                manager: firmwareManager,
                deviceVersion: bleManager.deviceFirmwareVersion
            )
        }
    }

    private func setupBLECallbacks() {
        bleManager.onReadyToSync = { [weak bleManager] in
            guard let bleManager = bleManager else { return }

            bleManager.syncAllSettings(from: alarmState)

            let alarmKit = AlarmKitManager.shared

            if alarmKit.wasAlarmStopped {
                bleManager.sendCommand(.stopAlarm)
                alarmKit.clearStoppedState()
            } else if alarmKit.isSnoozing {
                let elapsedMs = alarmKit.getSnoozeElapsedMs()
                let snoozeDurationMs: UInt32 = 10 * 60 * 1000

                if elapsedMs < snoozeDurationMs {
                    bleManager.sendSnoozeWithOffset(elapsedMs: elapsedMs)
                } else {
                    bleManager.sendCommand(.stopAlarm)
                }
            }
        }
    }
}

// MARK: - Top Bar View

struct TopBarView: View {
    @Bindable var alarmState: AlarmState
    var bleManager: BLEManager
    var firmwareManager: FirmwareUpdateManager
    var isDebugMode: Bool = false
    var onTapFirmware: () -> Void = {}

    var body: some View {
        HStack(spacing: 12) {
            Spacer()

            // Debug mode indicator (only shown when skipped connection)
            if isDebugMode {
                DebugStatusIndicatorView(connectionState: bleManager.connectionState)
                    .onTapGesture {
                        if bleManager.connectionState == .disconnected {
                            Haptics.light()
                            bleManager.startScanning()
                        }
                    }
            }

            // Firmware version + update badge (only once the device reports a version)
            if bleManager.deviceFirmwareVersion != nil || firmwareManager.updateAvailable {
                FirmwareStatusView(
                    firmwareManager: firmwareManager,
                    deviceVersion: bleManager.deviceFirmwareVersion,
                    onTap: {
                        Haptics.light()
                        onTapFirmware()
                    }
                )
            }

            // Battery indicator
            BatteryIndicatorView(level: alarmState.deviceBatteryLevel)
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - Debug Status Indicator (Developer Mode Only)

struct DebugStatusIndicatorView: View {
    let connectionState: ConnectionState

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "ant.fill")
                .font(.system(size: 10))
                .foregroundColor(.red.opacity(0.8))

            Text(statusText)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(statusColor)

            if connectionState == .scanning || connectionState == .connecting {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 12, height: 12)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(Color.black.opacity(0.3))
                .overlay(
                    Capsule()
                        .stroke(Color.red.opacity(0.3), lineWidth: 1)
                )
        )
    }

    private var statusText: String {
        switch connectionState {
        case .connected:
            return "DEV:CONNECTED"
        case .connecting:
            return "DEV:LINKING"
        case .scanning:
            return "DEV:SCANNING"
        case .disconnected:
            return "DEV:OFFLINE"
        }
    }

    private var statusColor: Color {
        switch connectionState {
        case .connected:
            return .green
        case .connecting, .scanning:
            return .orange
        case .disconnected:
            return .red.opacity(0.8)
        }
    }
}

// MARK: - Alarm Card View

struct AlarmCardView: View {
    @Bindable var alarmState: AlarmState
    var bleManager: BLEManager
    var alarmKitManager: AlarmKitManager
    var onEditTime: () -> Void
    var onEditTone: () -> Void

    @State private var showConfirmButton = false

    var body: some View {
        VStack(spacing: 24) {
            // Time display - large, tappable
            Button(action: onEditTime) {
                HStack(alignment: .top, spacing: 4) {
                    Text(timeString)
                        .font(.system(size: 72, weight: .thin, design: .default))
                        .foregroundColor(SweetStartColors.textOnDark)
                        .monospacedDigit()

                    Text(periodString)
                        .font(.system(size: 20, weight: .medium, design: .rounded))
                        .foregroundColor(SweetStartColors.textOnDark.opacity(0.7))
                        .padding(.top, 12)
                }
            }
            .buttonStyle(.plain)
            .disabled(alarmState.mode == .nightlight)
            .opacity(alarmState.mode == .nightlight ? 0.6 : 1.0)

            // Sunrise duration picker
            if alarmState.mode == .alarm {
                SunriseDurationPicker(
                    selection: $alarmState.sunriseDuration,
                    onChange: {
                        showConfirmButton = true
                        alarmState.saveToDefaults()
                    }
                )
            }

            // Tone selector
            if alarmState.mode == .alarm {
                Button(action: onEditTone) {
                    HStack {
                        Image(systemName: "music.note")
                            .font(.system(size: 16))

                        Text(alarmState.alarmTone.displayName)
                            .font(SweetStartTypography.body)

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .foregroundColor(SweetStartColors.textOnDark)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(.ultraThinMaterial)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(SweetStartColors.glassBorder, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
            }

            // Set/Cancel alarm button
            if alarmState.mode == .alarm {
                if alarmKitManager.isAlarmScheduled {
                    // Cancel button
                    Button {
                        cancelAlarm()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 18))
                            Text("Cancel Alarm")
                                .font(SweetStartTypography.headline)
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(Color.red.opacity(0.8))
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    // Set alarm button
                    Button {
                        setAlarm()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "alarm.fill")
                                .font(.system(size: 18))
                            Text("Set Alarm")
                                .font(SweetStartTypography.headline)
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(
                                    LinearGradient(
                                        colors: [SweetStartColors.clockOrange, SweetStartColors.sunOrange],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .shadow(color: SweetStartColors.sunOrange.opacity(0.4), radius: 10, x: 0, y: 5)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(24)
        .glassCard(cornerRadius: 24)
    }

    private var timeString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = alarmState.mode == .nightlight ? "h:mm" : "h:mm"

        if alarmState.mode == .nightlight {
            return formatter.string(from: Date())
        } else {
            return formatter.string(from: alarmState.alarmTime)
        }
    }

    private var periodString: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "a"

        if alarmState.mode == .nightlight {
            return formatter.string(from: Date())
        } else {
            return formatter.string(from: alarmState.alarmTime)
        }
    }

    private func setAlarm() {
        Haptics.success()

        bleManager.setAlarmTime(alarmState.alarmTime)
        bleManager.setSunriseDuration(alarmState.sunriseDuration)
        bleManager.setAlarmTone(alarmState.alarmTone)
        bleManager.sendCommand(.confirmAlarm)

        if alarmKitManager.isAuthorized {
            Task {
                try? await alarmKitManager.scheduleAlarm(
                    at: alarmState.alarmTime,
                    tone: alarmState.alarmTone
                )
            }
        }
    }

    private func cancelAlarm() {
        Haptics.medium()

        bleManager.sendCommand(.stopAlarm)

        Task {
            await alarmKitManager.cancelAlarm()
        }
    }
}

// MARK: - Sunrise Duration Picker

struct SunriseDurationPicker: View {
    @Binding var selection: SunriseDuration
    var onChange: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Text("Sunrise Duration")
                .font(SweetStartTypography.caption)
                .foregroundColor(SweetStartColors.textOnDark.opacity(0.7))

            HStack(spacing: 0) {
                ForEach(SunriseDuration.allCases, id: \.rawValue) { duration in
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            selection = duration
                        }
                        Haptics.selection()
                        onChange()
                    } label: {
                        Text("\(duration.rawValue)")
                            .font(SweetStartTypography.subheadline)
                            .fontWeight(selection == duration ? .semibold : .regular)
                            .foregroundColor(selection == duration ? .white : SweetStartColors.textOnDark.opacity(0.7))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(selection == duration ? SweetStartColors.clockOrange : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(SweetStartColors.glassBorder, lineWidth: 1)
                    )
            )

            Text("minutes before alarm")
                .font(SweetStartTypography.caption)
                .foregroundColor(SweetStartColors.textOnDark.opacity(0.5))
        }
    }
}

// MARK: - Connection Indicator

struct ConnectionIndicatorView: View {
    let state: ConnectionState

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(indicatorColor)
                .frame(width: 8, height: 8)

            if state == .scanning {
                ProgressView()
                    .scaleEffect(0.5)
                    .frame(width: 12, height: 12)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassBackground(cornerRadius: 20)
    }

    private var indicatorColor: Color {
        switch state {
        case .connected:
            return SweetStartColors.connected
        case .connecting, .scanning:
            return SweetStartColors.connecting
        case .disconnected:
            return SweetStartColors.disconnected
        }
    }
}

// MARK: - Battery Indicator

struct BatteryIndicatorView: View {
    let level: Int

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: batteryIcon)
                .font(.system(size: 14))
                .foregroundColor(batteryColor)

            Text("\(level)%")
                .font(SweetStartTypography.caption)
                .foregroundColor(SweetStartColors.textOnDark.opacity(0.9))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .glassBackground(cornerRadius: 20)
    }

    private var batteryIcon: String {
        if level > 75 { return "battery.100" }
        if level > 50 { return "battery.75" }
        if level > 25 { return "battery.50" }
        return "battery.25"
    }

    private var batteryColor: Color {
        if level > 50 { return SweetStartColors.batteryGood }
        if level > 20 { return SweetStartColors.batteryMedium }
        return SweetStartColors.batteryLow
    }
}

// MARK: - Bottom Status View

struct BottomStatusView: View {
    let isAlarmScheduled: Bool
    let sunriseDuration: SunriseDuration

    var body: some View {
        if isAlarmScheduled {
            HStack(spacing: 8) {
                Image(systemName: "sunrise.fill")
                    .font(.system(size: 14))
                    .foregroundColor(SweetStartColors.clockOrange)

                Text("Sunrise begins \(sunriseDuration.rawValue) min before alarm")
                    .font(SweetStartTypography.caption)
                    .foregroundColor(SweetStartColors.textOnDark.opacity(0.7))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassBackground(cornerRadius: 20)
            .transition(.opacity.combined(with: .scale))
        }
    }
}

// MARK: - Alarm Edit Sheet

struct AlarmEditSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var alarmState: AlarmState
    var bleManager: BLEManager
    var alarmKitManager: AlarmKitManager

    @State private var selectedTime: Date

    init(alarmState: AlarmState, bleManager: BLEManager, alarmKitManager: AlarmKitManager) {
        self.alarmState = alarmState
        self.bleManager = bleManager
        self.alarmKitManager = alarmKitManager
        self._selectedTime = State(initialValue: alarmState.alarmTime)
    }

    var body: some View {
        NavigationView {
            VStack(spacing: 0) {
                // Time picker
                DatePicker(
                    "Alarm Time",
                    selection: $selectedTime,
                    displayedComponents: .hourAndMinute
                )
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .padding(.top, 20)

                Spacer()
            }
            .background(Color(UIColor.systemGroupedBackground))
            .navigationTitle("Set Alarm Time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveTime()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func saveTime() {
        alarmState.alarmTime = selectedTime
        alarmState.saveToDefaults()
        bleManager.setAlarmTime(selectedTime)
        Haptics.success()
    }
}

// MARK: - Tone Picker Sheet

struct TonePickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var selectedTone: AlarmTone
    var onConfirm: () -> Void

    private let audioManager = AudioManager.shared
    @State private var previewingTone: AlarmTone?

    var body: some View {
        NavigationView {
            List {
                ForEach(AlarmTone.allCases, id: \.rawValue) { tone in
                    Button {
                        selectedTone = tone
                        playPreview(tone)
                    } label: {
                        HStack {
                            Circle()
                                .fill(tone.color)
                                .frame(width: 32, height: 32)
                                .overlay(
                                    Image(systemName: previewingTone == tone ? "speaker.wave.2.fill" : "music.note")
                                        .font(.system(size: 14))
                                        .foregroundColor(.white)
                                )

                            Text(tone.displayName)
                                .foregroundColor(.primary)

                            Spacer()

                            if selectedTone == tone {
                                Image(systemName: "checkmark")
                                    .foregroundColor(SweetStartColors.clockOrange)
                                    .fontWeight(.semibold)
                            }
                        }
                    }
                    .listRowBackground(selectedTone == tone ? SweetStartColors.clockOrange.opacity(0.1) : Color.clear)
                }
            }
            .navigationTitle("Alarm Sound")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        audioManager.stopPreview()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        audioManager.stopPreview()
                        onConfirm()
                        Haptics.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
        .onDisappear {
            audioManager.stopPreview()
        }
    }

    private func playPreview(_ tone: AlarmTone) {
        audioManager.stopPreview()
        audioManager.playPreview(tone: tone)
        previewingTone = tone

        // Stop preview indicator after 5 seconds
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
            if previewingTone == tone {
                previewingTone = nil
            }
        }
    }
}

#Preview("Normal Mode") {
    let ble = BLEManager()
    MainView(
        alarmState: AlarmState(),
        bleManager: ble,
        firmwareManager: FirmwareUpdateManager(transport: ble)
    )
}

#Preview("Debug Mode") {
    let ble = BLEManager()
    MainView(
        alarmState: AlarmState(),
        bleManager: ble,
        firmwareManager: FirmwareUpdateManager(transport: ble),
        isDebugMode: true
    )
}
