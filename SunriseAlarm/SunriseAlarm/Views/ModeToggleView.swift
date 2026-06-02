//
//  ModeToggleView.swift
//  SunriseAlarm
//
//  Sweet Start - Mode toggle between nightlight and alarm
//

import SwiftUI

struct ModeToggleView: View {
    @Binding var mode: AppMode
    var onToggle: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            // Lightbulb icon (nightlight mode)
            Button {
                guard mode != .nightlight else { return }
                Haptics.selection()
                mode = .nightlight
                onToggle()
            } label: {
                Image(systemName: "lightbulb.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(mode == .nightlight ? SweetStartColors.textOnDark : SweetStartColors.textOnDark.opacity(0.5))
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(mode == .nightlight ? SweetStartColors.softPeach.opacity(0.4) : Color.clear)
                    )
            }
            .buttonStyle(.plain)

            // Alarm clock icon (alarm mode)
            Button {
                guard mode != .alarm else { return }
                Haptics.selection()
                mode = .alarm
                onToggle()
            } label: {
                Image(systemName: "alarm.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(mode == .alarm ? SweetStartColors.textOnDark : SweetStartColors.textOnDark.opacity(0.5))
                    .frame(width: 40, height: 40)
                    .background(
                        Circle()
                            .fill(mode == .alarm ? SweetStartColors.paleLavender.opacity(0.4) : Color.clear)
                    )
            }
            .buttonStyle(.plain)
        }
        .padding(4)
        .glassBackground(cornerRadius: 24)
        .animation(.easeInOut(duration: 0.2), value: mode)
    }
}

#Preview {
    ZStack {
        SkyGradient(timeOfDay: 0.3)

        VStack(spacing: 20) {
            HStack {
                ModeToggleView(mode: .constant(.alarm), onToggle: {})
                Spacer()
            }
            .padding()

            Spacer()
        }
    }
}
