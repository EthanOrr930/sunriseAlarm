//
//  CloudsView.swift
//  SunriseAlarm
//
//  Created by Ethan Orr on 12/27/25.
//

import SwiftUI

struct CloudsView: View {
    let timeOfDay: Double  // 0-1 representing midnight to midnight

    // Cloud visibility based on time
    // Four states matching sun position:
    // - Night (10pm-6am): fully visible (1.0)
    // - Dawn (6am-10am): fully visible (1.0)
    // - Midday (10am-6pm): hidden (0.0)
    // - Dusk (6pm-10pm): fully visible (1.0)
    private var cloudVisibility: Double {
        let hour = timeOfDay * 24

        if hour < 6 || hour >= 22 {
            // NIGHT - fully visible
            return 1.0
        } else if hour < 10 {
            // DAWN - fully visible
            return 1.0
        } else if hour < 12 {
            // Late morning - fading out (10am to noon)
            let t = (hour - 10) / 2
            return 1.0 - t  // 1.0 -> 0.0
        } else if hour < 16 {
            // MIDDAY - hidden (noon to 4pm)
            return 0.0
        } else if hour < 18 {
            // Late afternoon - fading in (4pm to 6pm)
            let t = (hour - 16) / 2
            return t  // 0.0 -> 1.0
        } else {
            // DUSK - fully visible (6pm to 10pm)
            return 1.0
        }
    }

    // Cloud inward offset - smooth single cycle through the day
    // Night: clouds move inward (negative = toward center)
    // Day: clouds move outward (positive = away from center, hidden)
    private var cloudInwardOffset: CGFloat {
        let hour = timeOfDay * 24

        // Simple smooth cycle:
        // Midnight (0): -80 (most inward)
        // 6am: 0 (neutral)
        // Noon (12): +100 (most outward, hidden)
        // 6pm: 0 (neutral)
        // Midnight: -80 (most inward again)

        if hour < 6 {
            // Midnight to 6am: move from -80 to 0 (outward)
            let t = hour / 6.0
            return CGFloat(-80 + 80 * t)
        } else if hour < 12 {
            // 6am to noon: move from 0 to +100 (outward)
            let t = (hour - 6) / 6.0
            return CGFloat(100 * t)
        } else if hour < 18 {
            // Noon to 6pm: move from +100 to 0 (inward)
            let t = (hour - 12) / 6.0
            return CGFloat(100 - 100 * t)
        } else {
            // 6pm to midnight: move from 0 to -80 (inward)
            let t = (hour - 18) / 6.0
            return CGFloat(-80 * t)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let height = geometry.size.height
            let visibility = cloudVisibility
            let offset = cloudInwardOffset  // Negative = inward, positive = outward

            // Left edge cloud - large, positioned to overflow left
            // Negative offset moves right (inward), positive moves left (outward)
            Image("left_edge_large_cloud1")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.55)
                .position(x: width * 0.08 - offset, y: height * 0.22)
                .opacity(visibility)

            // Left edge cloud 2 - lower position
            Image("left_edge_large_cloud2")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.5)
                .position(x: width * 0.1 - offset * 0.8, y: height * 0.52)
                .opacity(visibility)

            // Right edge cloud - large, positioned to overflow right
            // Negative offset moves left (inward), positive moves right (outward)
            Image("right_edge_large_cloud2")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.55)
                .position(x: width * 0.92 + offset, y: height * 0.38)
                .opacity(visibility)

            // Medium clouds - scattered in the middle area
            Image("medium_cloud1")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.28)
                .position(x: width * 0.78 + offset * 0.5, y: height * 0.18)
                .opacity(visibility)

            Image("medium_cloud2")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.25)
                .position(x: width * 0.22 - offset * 0.5, y: height * 0.35)
                .opacity(visibility)

            Image("medium_cloud3")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.22)
                .position(x: width * 0.85 + offset * 0.6, y: height * 0.55)
                .opacity(visibility)

            // Small clouds - accents
            Image("small_cloud1")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.15)
                .position(x: width * 0.15 - offset * 0.4, y: height * 0.15)
                .opacity(visibility)

            Image("small_cloud2")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.12)
                .position(x: width * 0.65 + offset * 0.3, y: height * 0.28)
                .opacity(visibility)

            Image("small_cloud3")
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: width * 0.14)
                .position(x: width * 0.35 - offset * 0.3, y: height * 0.58)
                .opacity(visibility)
        }
        .animation(.easeInOut(duration: 0.8), value: cloudInwardOffset)
        .animation(.easeInOut(duration: 0.5), value: cloudVisibility)
    }
}

#Preview("Sunrise - 6:30 AM") {
    ZStack {
        BackgroundView(brightness: 0.7, timeOfDay: 6.5 / 24)
        CloudsView(timeOfDay: 6.5 / 24)
    }
}

#Preview("Noon") {
    ZStack {
        BackgroundView(brightness: 0.7, timeOfDay: 12.0 / 24)
        CloudsView(timeOfDay: 12.0 / 24)
    }
}

#Preview("Sunset - 6:30 PM") {
    ZStack {
        BackgroundView(brightness: 0.7, timeOfDay: 18.5 / 24)
        CloudsView(timeOfDay: 18.5 / 24)
    }
}

#Preview("Midnight") {
    ZStack {
        BackgroundView(brightness: 0.7, timeOfDay: 0.0)
        CloudsView(timeOfDay: 0.0)
    }
}

#Preview("11 PM") {
    ZStack {
        BackgroundView(brightness: 0.7, timeOfDay: 23.0 / 24)
        CloudsView(timeOfDay: 23.0 / 24)
    }
}
