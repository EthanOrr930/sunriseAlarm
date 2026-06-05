//
//  FirmwareStatusView.swift
//  SunriseAlarm
//
//  Top-bar chip showing the device firmware version and an "update available"
//  badge. Tapping opens the update sheet. Orchestration only - all logic lives
//  in FirmwareUpdateManager.
//

import SwiftUI

struct FirmwareStatusView: View {
    var firmwareManager: FirmwareUpdateManager
    let deviceVersion: String?
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 13))
                    .foregroundColor(iconColor)

                Text(label)
                    .font(SweetStartTypography.caption)
                    .foregroundColor(SweetStartColors.textOnDark.opacity(0.9))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .glassBackground(cornerRadius: 20)
        }
        .buttonStyle(.plain)
    }

    private var iconName: String {
        firmwareManager.updateAvailable ? "arrow.down.circle.fill" : "cpu"
    }

    private var iconColor: Color {
        firmwareManager.updateAvailable
            ? SweetStartColors.sunOrange
            : SweetStartColors.textOnDark.opacity(0.7)
    }

    private var label: String {
        if firmwareManager.updateAvailable, let latest = firmwareManager.latestVersion {
            return "Update \(latest)"
        }
        if let deviceVersion { return "v\(deviceVersion)" }
        return "—"
    }
}
