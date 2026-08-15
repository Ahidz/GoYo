//
//  GoyoWidgetBundle.swift
//  GoyoWidget
//
//  Created by 고유석 on 8/14/26.
//

import WidgetKit
import SwiftUI

@main
struct GoyoWidgetBundle: WidgetBundle {
    var body: some Widget {
        GoyoWidget()
        GoyoWidgetControl()
        GoyoWidgetLiveActivity()
    }
}
