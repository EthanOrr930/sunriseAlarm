//
//  ConnectionView.swift
//  SunriseAlarm
//
//  "Wake up the Sun" - Connection screen with debug mode
//

import SwiftUI

struct ConnectionView: View {
    @Bindable var alarmState: AlarmState
    var bleManager: BLEManager
    var onConnected: () -> Void
    var onDebugSkip: () -> Void

    @State private var isAnimating = false
    @State private var showError = false
    @State private var pulseAnimation = false
    @State private var floatOffset: CGFloat = 0
    @State private var showDebugToggle = false
    @State private var debugTapCount = 0

    private var statusText: String {
        switch bleManager.connectionState {
        case .scanning:
            return "Looking for your sunrise lamp..."
        case .connecting:
            return "Connecting..."
        case .connected:
            return "Connected!"
        case .disconnected:
            return "Shake your lamp to wake it up"
        }
    }

    private var isSearching: Bool {
        bleManager.connectionState == .scanning || bleManager.connectionState == .connecting
    }

    var body: some View {
        ZStack {
            // Night sky gradient
            LinearGradient(
                colors: [
                    SweetStartColors.nightTop,
                    SweetStartColors.nightMiddle,
                    SweetStartColors.nightBottom
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            // Soft stars
            SoftStarsView()

            // Floating clouds (simplified)
            FloatingCloudsView()

            VStack(spacing: 0) {
                // Debug mode toggle (hidden, revealed by tapping corner)
                HStack {
                    Spacer()

                    if showDebugToggle {
                        Button {
                            Haptics.medium()
                            onDebugSkip()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "ant.fill")
                                    .font(.system(size: 12))
                                Text("Debug: Skip")
                                    .font(SweetStartTypography.caption)
                            }
                            .foregroundColor(SweetStartColors.textOnDark.opacity(0.7))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule()
                                    .fill(Color.red.opacity(0.3))
                                    .overlay(
                                        Capsule()
                                            .stroke(Color.red.opacity(0.5), lineWidth: 1)
                                    )
                            )
                        }
                        .transition(.opacity.combined(with: .scale))
                    }

                    // Hidden tap area to reveal debug toggle
                    Rectangle()
                        .fill(Color.clear)
                        .frame(width: 60, height: 60)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            debugTapCount += 1
                            if debugTapCount >= 3 {
                                withAnimation(.spring(response: 0.3)) {
                                    showDebugToggle.toggle()
                                }
                                debugTapCount = 0
                            }

                            // Reset tap count after delay
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                debugTapCount = 0
                            }
                        }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)

                Spacer()

                // Sleeping sun - simplified design
                ZStack {
                    // Outer glow
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    SweetStartColors.sunOrange.opacity(0.25),
                                    SweetStartColors.sunYellow.opacity(0.1),
                                    Color.clear
                                ],
                                center: .center,
                                startRadius: 60,
                                endRadius: 160
                            )
                        )
                        .frame(width: 320, height: 320)
                        .scaleEffect(pulseAnimation ? 1.08 : 1.0)

                    // Sun body
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [
                                    SweetStartColors.sunYellow,
                                    SweetStartColors.sunOrange
                                ],
                                center: .topLeading,
                                startRadius: 0,
                                endRadius: 140
                            )
                        )
                        .frame(width: 160, height: 160)
                        .shadow(color: SweetStartColors.sunOrange.opacity(0.5), radius: 40, x: 0, y: 10)

                    // Sleeping face - minimal zen style
                    VStack(spacing: 12) {
                        // Closed eyes (simple curves)
                        HStack(spacing: 32) {
                            ClosedEyeShape()
                                .stroke(SweetStartColors.textPrimary.opacity(0.5), lineWidth: 3)
                                .frame(width: 22, height: 10)

                            ClosedEyeShape()
                                .stroke(SweetStartColors.textPrimary.opacity(0.5), lineWidth: 3)
                                .frame(width: 22, height: 10)
                        }

                        // Small peaceful smile
                        Path { path in
                            path.move(to: CGPoint(x: 0, y: 0))
                            path.addQuadCurve(
                                to: CGPoint(x: 20, y: 0),
                                control: CGPoint(x: 10, y: 6)
                            )
                        }
                        .stroke(SweetStartColors.textPrimary.opacity(0.4), lineWidth: 2.5)
                        .frame(width: 20, height: 8)
                    }
                    .offset(y: -5)

                    // Floating Zs animation
                    FloatingZsView()
                        .offset(x: 70, y: -60)

                    // Pulse rings when searching
                    if isSearching {
                        ForEach(0..<3, id: \.self) { index in
                            Circle()
                                .stroke(
                                    SweetStartColors.sunOrange.opacity(0.3 - Double(index) * 0.08),
                                    lineWidth: 2
                                )
                                .frame(width: 180 + CGFloat(index) * 50, height: 180 + CGFloat(index) * 50)
                                .scaleEffect(pulseAnimation ? 1.15 : 1.0)
                                .opacity(pulseAnimation ? 0 : 0.8)
                        }
                    }
                }
                .offset(y: floatOffset)
                .rotationEffect(.degrees(isAnimating ? -2 : 2))

                Spacer()
                    .frame(height: 40)

                // Title and status
                VStack(spacing: 12) {
                    Text("Please shake the alarm clock to wake it up.")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .foregroundColor(SweetStartColors.textOnDark)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)

                    Text(statusText)
                        .font(SweetStartTypography.body)
                        .foregroundColor(SweetStartColors.textOnDark.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .animation(.none, value: statusText)
                }

                Spacer()
                    .frame(height: 40)

                // Connection status button
                Button {
                    if bleManager.connectionState == .disconnected {
                        Haptics.light()
                        bleManager.startScanning()
                    }
                } label: {
                    HStack(spacing: 12) {
                        if isSearching {
                            ProgressView()
                                .progressViewStyle(CircularProgressViewStyle(tint: SweetStartColors.softPeach))
                                .scaleEffect(0.8)
                        } else {
                            Circle()
                                .fill(statusIndicatorColor)
                                .frame(width: 8, height: 8)
                        }

                        Text(isSearching ? "Searching..." : "Tap to retry")
                            .font(SweetStartTypography.subheadline)
                            .foregroundColor(SweetStartColors.textOnDark.opacity(0.9))
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .background(
                        Capsule()
                            .fill(.ultraThinMaterial)
                            .overlay(
                                Capsule()
                                    .stroke(SweetStartColors.glassBorder, lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(.plain)
                .disabled(isSearching)

                // Error message
                if let error = bleManager.lastError, showError {
                    Text(error)
                        .font(SweetStartTypography.caption)
                        .foregroundColor(SweetStartColors.batteryLow)
                        .padding(.top, 12)
                        .transition(.opacity)
                }

                Spacer()
                    .frame(height: 60)
            }
        }
        .onAppear {
            startAnimations()
            if bleManager.connectionState == .disconnected {
                bleManager.startScanning()
            }
        }
        .onChange(of: bleManager.connectionState) { _, newState in
            if newState == .connected {
                Haptics.success()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    onConnected()
                }
            }
        }
        .onChange(of: bleManager.lastError) { _, error in
            if error != nil {
                withAnimation {
                    showError = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    withAnimation {
                        showError = false
                    }
                }
            }
        }
    }

    private var statusIndicatorColor: Color {
        switch bleManager.connectionState {
        case .connected:
            return SweetStartColors.connected
        case .connecting, .scanning:
            return SweetStartColors.connecting
        case .disconnected:
            return SweetStartColors.paleLavender
        }
    }

    private func startAnimations() {
        // Gentle rocking
        withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) {
            isAnimating = true
        }

        // Floating motion
        withAnimation(.easeInOut(duration: 3.5).repeatForever(autoreverses: true)) {
            floatOffset = -12
        }

        // Pulse animation
        withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) {
            pulseAnimation = true
        }
    }
}

// MARK: - Closed Eye Shape

struct ClosedEyeShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.maxY),
            control: CGPoint(x: rect.midX, y: 0)
        )
        return path
    }
}

// MARK: - Soft Stars View

struct SoftStarsView: View {
    private let starPositions: [(x: CGFloat, y: CGFloat, size: CGFloat, opacity: Double)] = [
        (0.1, 0.08, 4, 0.6),
        (0.85, 0.06, 5, 0.7),
        (0.45, 0.04, 6, 0.8),
        (0.72, 0.15, 4, 0.5),
        (0.25, 0.12, 3, 0.4),
        (0.92, 0.22, 5, 0.6),
        (0.08, 0.28, 4, 0.5),
        (0.55, 0.10, 5, 0.6),
        (0.38, 0.20, 3, 0.4),
        (0.78, 0.04, 4, 0.5),
        (0.15, 0.24, 5, 0.6),
        (0.65, 0.18, 4, 0.5),
        (0.30, 0.06, 3, 0.4),
        (0.50, 0.26, 4, 0.5),
        (0.88, 0.13, 5, 0.7),
    ]

    @State private var twinkle = false

    var body: some View {
        GeometryReader { geometry in
            ForEach(0..<starPositions.count, id: \.self) { index in
                let star = starPositions[index]
                Circle()
                    .fill(Color.white.opacity(star.opacity * (twinkle ? 0.6 : 1.0)))
                    .frame(width: star.size, height: star.size)
                    .blur(radius: 0.5)
                    .position(
                        x: star.x * geometry.size.width,
                        y: star.y * geometry.size.height
                    )
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.5).repeatForever(autoreverses: true)) {
                twinkle = true
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Floating Clouds View

struct FloatingCloudsView: View {
    @State private var cloudOffset1: CGFloat = 0
    @State private var cloudOffset2: CGFloat = 0

    var body: some View {
        GeometryReader { geometry in
            // Cloud 1 - left side
            CloudShape()
                .fill(Color.white.opacity(0.06))
                .frame(width: 140, height: 45)
                .offset(x: -30 + cloudOffset1, y: geometry.size.height * 0.28)

            // Cloud 2 - right side
            CloudShape()
                .fill(Color.white.opacity(0.05))
                .frame(width: 120, height: 38)
                .offset(x: geometry.size.width - 90 + cloudOffset2, y: geometry.size.height * 0.38)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 10).repeatForever(autoreverses: true)) {
                cloudOffset1 = 40
            }
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) {
                cloudOffset2 = -50
            }
        }
        .allowsHitTesting(false)
    }
}

struct CloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()

        let width = rect.width
        let height = rect.height

        path.move(to: CGPoint(x: width * 0.2, y: height * 0.7))
        path.addQuadCurve(
            to: CGPoint(x: width * 0.35, y: height * 0.3),
            control: CGPoint(x: width * 0.1, y: height * 0.3)
        )
        path.addQuadCurve(
            to: CGPoint(x: width * 0.55, y: height * 0.25),
            control: CGPoint(x: width * 0.4, y: height * 0.1)
        )
        path.addQuadCurve(
            to: CGPoint(x: width * 0.8, y: height * 0.4),
            control: CGPoint(x: width * 0.7, y: height * 0.15)
        )
        path.addQuadCurve(
            to: CGPoint(x: width * 0.9, y: height * 0.7),
            control: CGPoint(x: width * 0.95, y: height * 0.5)
        )
        path.addLine(to: CGPoint(x: width * 0.2, y: height * 0.7))
        path.closeSubpath()

        return path
    }
}

// MARK: - Floating Zs View

struct FloatingZsView: View {
    var body: some View {
        ZStack {
            // Three Z letters with different sizes, speeds, and trajectories
            // Each one drifts independently to the top-right
            FloatingZ(
                size: 20,
                duration: 2.8,
                startDelay: 0,
                driftX: 25,
                driftY: -40
            )
            FloatingZ(
                size: 15,
                duration: 2.2,
                startDelay: 0.9,
                driftX: 18,
                driftY: -55
            )
            FloatingZ(
                size: 11,
                duration: 1.8,
                startDelay: 1.6,
                driftX: 12,
                driftY: -70
            )
        }
    }
}

struct FloatingZ: View {
    let size: CGFloat
    let duration: Double
    let startDelay: Double
    let driftX: CGFloat
    let driftY: CGFloat

    @State private var xOffset: CGFloat = 0
    @State private var yOffset: CGFloat = 0
    @State private var opacity: Double = 0
    @State private var scale: CGFloat = 0.5

    // Unique cycle time for each Z (asynchronous)
    private var cycleTime: Double { duration + 0.5 }

    var body: some View {
        Text("z")
            .font(.system(size: size, weight: .bold, design: .rounded))
            .foregroundColor(SweetStartColors.textOnDark)
            .scaleEffect(scale)
            .offset(x: xOffset, y: yOffset)
            .opacity(opacity)
            .onAppear {
                // Start the first animation after the delay
                DispatchQueue.main.asyncAfter(deadline: .now() + startDelay) {
                    startAnimationCycle()
                }

                // Set up repeating timer for subsequent cycles
                // Each Z has its own timer with unique timing
                Timer.scheduledTimer(withTimeInterval: cycleTime + startDelay, repeats: false) { _ in
                    Timer.scheduledTimer(withTimeInterval: cycleTime, repeats: true) { _ in
                        startAnimationCycle()
                    }
                }
            }
    }

    private func startAnimationCycle() {
        // Reset to starting position
        xOffset = 0
        yOffset = 0
        opacity = 0
        scale = 0.5

        // Fade in and scale up quickly
        withAnimation(.easeOut(duration: 0.3)) {
            opacity = 0.8
            scale = 1.0
        }

        // Drift to top-left with easing
        withAnimation(.easeOut(duration: duration)) {
            xOffset = driftX
            yOffset = driftY
        }

        // Fade out and shrink as it drifts
        withAnimation(.easeIn(duration: duration * 0.6).delay(duration * 0.4)) {
            opacity = 0
            scale = 0.6
        }
    }
}

#Preview {
    ConnectionView(
        alarmState: AlarmState(),
        bleManager: BLEManager(),
        onConnected: {},
        onDebugSkip: {}
    )
}
