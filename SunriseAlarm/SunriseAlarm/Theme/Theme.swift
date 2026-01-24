//
//  Theme.swift
//  SunriseAlarm
//
//  Sweet Start - Design system with native Apple Clock-inspired aesthetics
//

import SwiftUI
import UIKit

// MARK: - Colors

enum SweetStartColors {
    // Primary sun colors
    static let sunYellow = Color(red: 1.0, green: 0.85, blue: 0.4)
    static let sunOrange = Color(red: 1.0, green: 0.6, blue: 0.3)
    static let sunPink = Color(red: 1.0, green: 0.5, blue: 0.5)
    static let sunCoral = Color(red: 1.0, green: 0.45, blue: 0.4)

    // Soft pastel accents
    static let softPeach = Color(red: 1.0, green: 0.85, blue: 0.8)
    static let paleLavender = Color(red: 0.85, green: 0.8, blue: 0.95)
    static let mintGreen = Color(red: 0.7, green: 0.95, blue: 0.85)

    // Active/Interactive states
    static let peachActive = Color(red: 1.0, green: 0.65, blue: 0.5)

    // Night sky colors
    static let nightTop = Color(red: 0.12, green: 0.12, blue: 0.25)
    static let nightMiddle = Color(red: 0.2, green: 0.18, blue: 0.35)
    static let nightBottom = Color(red: 0.35, green: 0.30, blue: 0.50)

    // Text colors
    static let textPrimary = Color(red: 0.25, green: 0.2, blue: 0.15)
    static let textOnDark = Color.white
    static let textSecondary = Color(red: 0.5, green: 0.45, blue: 0.4)

    // UI elements
    static let glassBorder = Color.white.opacity(0.2)
    static let glassBackground = Color.white.opacity(0.15)

    // Status indicators
    static let connected = Color.green
    static let connecting = Color.orange
    static let disconnected = Color.red.opacity(0.7)

    // Battery
    static let batteryGood = Color.green
    static let batteryMedium = Color.orange
    static let batteryLow = Color.red

    // Native Clock-inspired orange
    static let clockOrange = Color(red: 1.0, green: 0.58, blue: 0.0)

    // Background for alarm list (native Clock style)
    static let alarmListBackground = Color(UIColor.systemGroupedBackground)
    static let alarmRowBackground = Color(UIColor.secondarySystemGroupedBackground)
}

// MARK: - Typography

enum SweetStartTypography {
    // Large display for time (native Clock style)
    static let timeDisplay = Font.system(size: 48, weight: .light, design: .rounded)
    static let timeLarge = Font.system(size: 72, weight: .thin, design: .default)

    // Headers
    static let title = Font.system(size: 28, weight: .semibold, design: .rounded)
    static let headline = Font.system(size: 17, weight: .semibold, design: .rounded)

    // Body text
    static let body = Font.system(size: 17, weight: .regular, design: .rounded)
    static let subheadline = Font.system(size: 15, weight: .medium, design: .rounded)

    // Small text
    static let caption = Font.system(size: 13, weight: .regular, design: .rounded)
    static let footnote = Font.system(size: 11, weight: .regular, design: .rounded)

    // Native Clock-style time picker
    static let pickerTime = Font.system(size: 56, weight: .regular, design: .default)
}

// MARK: - Sky Gradient View

struct SkyGradient: View {
    let timeOfDay: Double  // 0-1 representing midnight to midnight

    var body: some View {
        LinearGradient(
            colors: gradientColors,
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.5), value: timeOfDay)
    }

    private var gradientColors: [Color] {
        let hour = timeOfDay * 24

        if hour < 5 {
            // Deep night (midnight - 5am)
            return [
                SweetStartColors.nightTop,
                SweetStartColors.nightMiddle,
                SweetStartColors.nightBottom
            ]
        } else if hour < 7 {
            // Dawn (5am - 7am)
            let t = (hour - 5) / 2
            return [
                blend(SweetStartColors.nightTop, with: Color(red: 0.4, green: 0.3, blue: 0.5), t: t),
                blend(SweetStartColors.nightMiddle, with: SweetStartColors.softPeach, t: t),
                blend(SweetStartColors.nightBottom, with: SweetStartColors.sunOrange.opacity(0.6), t: t)
            ]
        } else if hour < 10 {
            // Sunrise (7am - 10am)
            let t = (hour - 7) / 3
            return [
                blend(Color(red: 0.4, green: 0.3, blue: 0.5), with: Color(red: 0.5, green: 0.7, blue: 0.9), t: t),
                blend(SweetStartColors.softPeach, with: Color(red: 0.7, green: 0.85, blue: 0.95), t: t),
                blend(SweetStartColors.sunOrange.opacity(0.6), with: Color(red: 0.85, green: 0.9, blue: 0.95), t: t)
            ]
        } else if hour < 17 {
            // Day (10am - 5pm)
            return [
                Color(red: 0.5, green: 0.7, blue: 0.9),
                Color(red: 0.7, green: 0.85, blue: 0.95),
                Color(red: 0.85, green: 0.9, blue: 0.95)
            ]
        } else if hour < 19 {
            // Sunset (5pm - 7pm)
            let t = (hour - 17) / 2
            return [
                blend(Color(red: 0.5, green: 0.7, blue: 0.9), with: Color(red: 0.6, green: 0.4, blue: 0.5), t: t),
                blend(Color(red: 0.7, green: 0.85, blue: 0.95), with: SweetStartColors.sunOrange, t: t),
                blend(Color(red: 0.85, green: 0.9, blue: 0.95), with: SweetStartColors.sunPink, t: t)
            ]
        } else if hour < 21 {
            // Dusk (7pm - 9pm)
            let t = (hour - 19) / 2
            return [
                blend(Color(red: 0.6, green: 0.4, blue: 0.5), with: SweetStartColors.nightTop, t: t),
                blend(SweetStartColors.sunOrange, with: SweetStartColors.nightMiddle, t: t),
                blend(SweetStartColors.sunPink, with: SweetStartColors.nightBottom, t: t)
            ]
        } else {
            // Night (9pm - midnight)
            return [
                SweetStartColors.nightTop,
                SweetStartColors.nightMiddle,
                SweetStartColors.nightBottom
            ]
        }
    }

    private func blend(_ color1: Color, with color2: Color, t: Double) -> Color {
        let t = max(0, min(1, t))

        // Extract components using UIColor
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0

        UIColor(color1).getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        UIColor(color2).getRed(&r2, green: &g2, blue: &b2, alpha: &a2)

        return Color(
            red: Double(r1 + (r2 - r1) * CGFloat(t)),
            green: Double(g1 + (g2 - g1) * CGFloat(t)),
            blue: Double(b1 + (b2 - b1) * CGFloat(t))
        )
    }
}

// MARK: - View Extensions

extension View {
    func glassBackground(cornerRadius: CGFloat = 16) -> some View {
        self.background(
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(SweetStartColors.glassBorder, lineWidth: 1)
                )
        )
    }

    func glassCard(cornerRadius: CGFloat = 20) -> some View {
        self.background(
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(.regularMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius)
                        .stroke(SweetStartColors.glassBorder, lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.1), radius: 10, x: 0, y: 5)
        )
    }
}

// MARK: - Preview

#Preview("Sky Gradients") {
    ScrollView(.horizontal) {
        HStack(spacing: 0) {
            ForEach(0..<24, id: \.self) { hour in
                SkyGradient(timeOfDay: Double(hour) / 24.0)
                    .frame(width: 100, height: 200)
                    .overlay(
                        Text("\(hour):00")
                            .font(.caption)
                            .foregroundColor(.white)
                            .padding(4)
                            .background(Color.black.opacity(0.5))
                            .cornerRadius(4),
                        alignment: .bottom
                    )
            }
        }
    }
}

#Preview("Colors") {
    VStack(spacing: 16) {
        HStack(spacing: 8) {
            Circle().fill(SweetStartColors.sunYellow).frame(width: 40, height: 40)
            Circle().fill(SweetStartColors.sunOrange).frame(width: 40, height: 40)
            Circle().fill(SweetStartColors.sunPink).frame(width: 40, height: 40)
            Circle().fill(SweetStartColors.sunCoral).frame(width: 40, height: 40)
        }

        HStack(spacing: 8) {
            Circle().fill(SweetStartColors.softPeach).frame(width: 40, height: 40)
            Circle().fill(SweetStartColors.paleLavender).frame(width: 40, height: 40)
            Circle().fill(SweetStartColors.mintGreen).frame(width: 40, height: 40)
            Circle().fill(SweetStartColors.clockOrange).frame(width: 40, height: 40)
        }
    }
    .padding()
    .background(Color.gray.opacity(0.2))
}
