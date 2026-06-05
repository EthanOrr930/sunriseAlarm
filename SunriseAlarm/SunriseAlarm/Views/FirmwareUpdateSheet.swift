//
//  FirmwareUpdateSheet.swift
//  SunriseAlarm
//
//  Firmware update UI: shows the available version + notes, drives the
//  download/transfer progress, and warns the user to keep the app open during
//  the BLE transfer. Orchestration only - actions call FirmwareUpdateManager.
//

import SwiftUI

struct FirmwareUpdateSheet: View {
    @Environment(\.dismiss) private var dismiss
    var manager: FirmwareUpdateManager
    let deviceVersion: String?

    var body: some View {
        NavigationView {
            VStack(spacing: 24) {
                Image(systemName: headerIcon)
                    .font(.system(size: 52))
                    .foregroundColor(SweetStartColors.clockOrange)
                    .padding(.top, 32)

                Text(headerTitle)
                    .font(SweetStartTypography.title)
                    .multilineTextAlignment(.center)

                versionLine
                phaseContent

                Spacer()
                actionButtons.padding(.bottom, 24)
            }
            .padding(.horizontal, 24)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }.disabled(isBusy)
                }
            }
        }
        .onChange(of: manager.otaPhase) { _, phase in
            // Keep the screen awake during the multi-minute BLE transfer.
            UIApplication.shared.isIdleTimerDisabled = (phase == .transferring || phase == .verifying)
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    // MARK: - Sections

    @ViewBuilder private var versionLine: some View {
        VStack(spacing: 4) {
            if let device = deviceVersion {
                Text("Installed: v\(device)")
                    .font(SweetStartTypography.subheadline)
                    .foregroundColor(SweetStartColors.textSecondary)
            }
            if manager.updateAvailable, let latest = manager.latestVersion {
                Text("Available: v\(latest)")
                    .font(SweetStartTypography.subheadline)
                    .foregroundColor(SweetStartColors.clockOrange)
            }
            if let notes = manager.releaseNotes, !notes.isEmpty, manager.updateAvailable {
                Text(notes)
                    .font(SweetStartTypography.caption)
                    .foregroundColor(SweetStartColors.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
        }
    }

    @ViewBuilder private var phaseContent: some View {
        switch manager.otaPhase {
        case .downloading:
            progress(value: manager.downloadProgress, label: "Downloading…")
        case .transferring:
            progress(value: manager.transferProgress, label: "Installing… keep this app open")
        case .verifying:
            busy("Verifying…")
        case .confirming:
            busy("Finalizing…")
        case .failed:
            Text(manager.lastError ?? "Update failed.")
                .font(SweetStartTypography.caption)
                .foregroundColor(SweetStartColors.batteryLow)
                .multilineTextAlignment(.center)
        default:
            EmptyView()
        }
    }

    @ViewBuilder private var actionButtons: some View {
        switch manager.otaPhase {
        case .idle, .failed:
            if manager.updateAvailable {
                primaryButton(manager.otaPhase == .failed ? "Retry" : "Install Update") {
                    manager.startUpdate()
                }
            } else {
                Text("Firmware is up to date.")
                    .font(SweetStartTypography.subheadline)
                    .foregroundColor(SweetStartColors.textSecondary)
            }
        case .done:
            primaryButton("Done") { dismiss() }
        default:
            Button("Cancel") { manager.cancel() }
                .font(SweetStartTypography.subheadline)
                .foregroundColor(SweetStartColors.batteryLow)
        }
    }

    // MARK: - Small builders

    private func progress(value: Double, label: String) -> some View {
        VStack(spacing: 8) {
            ProgressView(value: value)
                .tint(SweetStartColors.clockOrange)
            Text(label)
                .font(SweetStartTypography.caption)
                .foregroundColor(SweetStartColors.textSecondary)
        }
    }

    private func busy(_ label: String) -> some View {
        VStack(spacing: 8) {
            ProgressView()
            Text(label)
                .font(SweetStartTypography.caption)
                .foregroundColor(SweetStartColors.textSecondary)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(SweetStartTypography.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(SweetStartColors.clockOrange)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }

    // MARK: - State

    private var isBusy: Bool {
        switch manager.otaPhase {
        case .downloading, .transferring, .verifying, .confirming: return true
        default: return false
        }
    }

    private var headerIcon: String {
        switch manager.otaPhase {
        case .done: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        default: return "cpu"
        }
    }

    private var headerTitle: String {
        switch manager.otaPhase {
        case .done: return "Update Complete"
        case .failed: return "Update Failed"
        case .idle: return manager.updateAvailable ? "Firmware Update" : "Device Firmware"
        default: return "Updating Firmware"
        }
    }
}
