//
//  SunriseAlarmLiveActivityWidgetBundle.swift
//  SunriseAlarmLiveActivityWidget
//
//  Created by Ethan Orr on 1/12/26.
//

import WidgetKit
import SwiftUI

@main
struct SunriseAlarmLiveActivityWidgetBundle: WidgetBundle {
    var body: some Widget {
        // AlarmKit Live Activity for alarm notifications
        SunriseAlarmLiveActivityWidgetLiveActivity()
    }
}
