//
//  BackgroundView.swift
//  SunriseAlarm
//
//  Sweet Start - Beautiful time-based sky gradients
//

import SwiftUI

struct BackgroundView: View {
    let brightness: Double
    let timeOfDay: Double  // 0-1 representing midnight to midnight

    var body: some View {
        ZStack {
            // Use the theme's SkyGradient
            SkyGradient(timeOfDay: timeOfDay)

            // Soft vignette overlay
            GeometryReader { geometry in
                RadialGradient(
                    colors: [
                        Color.clear,
                        Color.black.opacity(0.15)
                    ],
                    center: .center,
                    startRadius: geometry.size.width * 0.3,
                    endRadius: geometry.size.width * 0.9
                )
            }
            .ignoresSafeArea()

            // Darkness overlay for low brightness (nightlight mode dimming)
            Color.black
                .opacity(darknessOverlayOpacity)
                .ignoresSafeArea()
        }
    }

    private var darknessOverlayOpacity: Double {
        // Darkness overlay appears below 20% brightness (for nightlight dimming)
        max(0, (0.2 - brightness) * 2.0)
    }
}

#Preview("Dawn - 6:30 AM") {
    BackgroundView(brightness: 0.7, timeOfDay: 6.5 / 24)
}

#Preview("Morning - 8:30 AM") {
    BackgroundView(brightness: 0.8, timeOfDay: 8.5 / 24)
}

#Preview("Noon") {
    BackgroundView(brightness: 0.9, timeOfDay: 12.0 / 24)
}

#Preview("Afternoon") {
    BackgroundView(brightness: 0.85, timeOfDay: 15.0 / 24)
}

#Preview("Sunset - 6:30 PM") {
    BackgroundView(brightness: 0.7, timeOfDay: 18.5 / 24)
}

#Preview("Night - 10 PM") {
    BackgroundView(brightness: 0.5, timeOfDay: 22.0 / 24)
}
