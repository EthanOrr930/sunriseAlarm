//
//  Haptics.swift
//  SunriseAlarm
//
//  Created by Ethan Orr on 12/28/25.
//

import UIKit

enum Haptics {
    private static let lightGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let mediumGenerator = UIImpactFeedbackGenerator(style: .medium)
    private static let heavyGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notificationGenerator = UINotificationFeedbackGenerator()

    /// Light tap - for subtle feedback like scrolling through options
    static func light() {
        lightGenerator.impactOccurred()
    }

    /// Medium tap - for confirmations and selections
    static func medium() {
        mediumGenerator.impactOccurred()
    }

    /// Heavy tap - for important actions
    static func heavy() {
        heavyGenerator.impactOccurred()
    }

    /// Selection changed - for pickers and toggles
    static func selection() {
        selectionGenerator.selectionChanged()
    }

    /// Success notification
    static func success() {
        notificationGenerator.notificationOccurred(.success)
    }

    /// Warning notification
    static func warning() {
        notificationGenerator.notificationOccurred(.warning)
    }

    /// Error notification
    static func error() {
        notificationGenerator.notificationOccurred(.error)
    }
}
