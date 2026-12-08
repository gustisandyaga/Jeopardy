//
//  StatusLabelStyle.swift
//  JeopardyCompanion
//
//  A label whose SYMBOL carries the colour (correct / incorrect / warning) and
//  whose TEXT stays in the primary foreground. Coloured text measured poorly on
//  dark surfaces (incorrect red: APCA Lc 47); primary text is Lc ~106 there and
//  the symbol (a non-text element, 3:1 needed) is 6:1. Same approach as the
//  Host's result rows.
//

import SwiftUI

struct StatusLabelStyle: LabelStyle {
    var tint: Color

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            configuration.icon.foregroundStyle(tint)
            configuration.title.foregroundStyle(.primary)
        }
    }
}
