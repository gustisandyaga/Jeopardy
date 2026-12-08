//
//  CompanionColors.swift
//  JeopardyCompanion
//
//  The phone's palette. The navy / saffron family is the Host's (see
//  Jeopardy/Theme/JeopardyColors.swift), so the two apps read as one game; the
//  five buzzer states are new and are designed to stay apart for people with
//  colour-vision differences.
//
//  Colour is never the only carrier of a state (WCAG 1.4.1). Each buzzer state
//  also differs in SYMBOL, WORD, BORDER (dashed / solid / ring / outline /
//  double) and LUMINANCE: the two states most likely to be confused, Open
//  (green) and Locked Out (red), are a light fill with dark text versus a dark
//  fill with white text.
//
//  Measured with WCAG 2.x relative luminance and APCA 0.0.98G (|Lc|); the
//  large-text target here is WCAG >= 4.5 and Lc >= 60 (the labels are 28 pt+ bold).
//
//    Token                         pair                        WCAG    |Lc|
//    buzzerOpen                    #001A0B on #5CE8A0          11.72   77.3
//    buzzerActive                  white on #2347D9            7.06    88.5
//    buzzerActiveRing              #A9C0FF on black            11.67   69.3  (ring on a dark screen)
//                                  #2347D9 on white            7.06    83.5  (ring on a light screen)
//    buzzerQueued (outline)        #FFC24D on #2B1D00          10.23   73.8
//    buzzerLockedOut               white on #9B1C2B            8.09    91.3
//    buzzerDisabled                #F2F3F5 on #3F434B          8.94    89.3
//    buzzerDisabledBorder          #C5C9D0 on #3F434B          5.97    63.0
//    card text                     white on #002147            16.05   105
//    saffron on navy               #E8B923 on #002147          8.71    65.6
//    card secondary text           #C9D6EA on #002147          10.92   78.4
//    choice / pill text            white on #123C69            11.19   99.3
//    correct (light / dark)        #14692B on #F2F2F7 / #5FD97A on #1C1C1E   6.10 / 9.47    76 / 68
//    incorrect symbol (light/dark) #A8201A on #F2F2F7 / #FF6B63 on #1C1C1E   6.52 / 6.11    (symbol only; the
//                                  text beside it is primary: white on #1C1C1E 17.01, Lc 106)
//    info (light / dark)           #0B5CAD on #F2F2F7 / #6CB4FF on #1C1C1E   5.98 / 7.79    75 / 58
//    amber text (light / dark)     #A04100 on #F2F2F7 / #FF9F0A on #1C1C1E   5.79 / 8.28    74 / 61
//
//    emphasis outline (light / dark)  #002147 on #F2F2F7 / #C9D6EA on #1C1C1E       14.38 / 11.58   Lc 95 / 79
//    action fill, white label (light / dark)  #002147 / #3B6EA5                      16.05 / 5.30    Lc 105 / 81.5
//    eliminated option (light/dark) #4A4F57 on #E6E8EC / #B4B9C2 on #2A2D33  6.72 / 7.01    75 / 60
//
//  Known below the 75 body target (all pass the large-text 60): the Queued label (Lc 73.8) and the
//  green "Locked in" status lines in dark mode (Lc 68). Incorrect is no longer coloured text (see
//  StatusLabelStyle); Open was 67.8 and is now 77.3 (lighter fill #5CE8A0, darker label: a darker
//  fill would need a white label, and then Open and Locked Out would both be dark fills).
//  System backgrounds are approximated as #F2F2F7 / #1C1C1E (grouped
//  secondary). Not checked on a device.
//

import SwiftUI
import UIKit
import JeopardyKit

extension UIColor {
    /// `#RRGGBB`. `nonisolated`: dynamic-colour providers run on whatever thread
    /// UIKit/SwiftUI resolves colours on (see `Color.adaptive`).
    nonisolated convenience init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&value)
        self.init(
            red: CGFloat((value & 0xFF0000) >> 16) / 255,
            green: CGFloat((value & 0x00FF00) >> 8) / 255,
            blue: CGFloat(value & 0x0000FF) / 255,
            alpha: 1)
    }
}

extension Color {
    /// `#RRGGBB`.
    init(hex: String) {
        self.init(UIColor(hex: hex))
    }

    /// Swaps with the system appearance.
    ///
    /// The provider closure MUST be `@Sendable` and call only `nonisolated` code. This module
    /// defaults to `@MainActor`, so an unannotated closure would be inferred main-actor
    /// isolated, and UIKit resolves dynamic colours off the main thread while rendering. In
    /// Swift 6 that traps with "BUG IN CLIENT OF LIBDISPATCH: Block was expected to execute on
    /// queue com.apple.main-thread" (seen the first time a screen using one appeared: the
    /// "Wager locked in" line).
    static func adaptive(light: String, dark: String) -> Color {
        Color(UIColor { @Sendable traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    // Shared with the Host
    static let companionNavy = Color(hex: "#002147")
    static let companionNavyRaised = Color(hex: "#123C69")
    static let companionSaffron = Color(hex: "#E8B923")
    static let companionOnNavySecondary = Color(hex: "#C9D6EA")
    static let companionDailyDouble = Color(hex: "#FFB84D")   // on navy: 6.5-9.3:1 (Host token)

    // Text / symbols on the system background
    static let companionCorrect = adaptive(light: "#14692B", dark: "#5FD97A")
    static let companionIncorrect = adaptive(light: "#A8201A", dark: "#FF6B63")
    static let companionInfo = adaptive(light: "#0B5CAD", dark: "#6CB4FF")
    static let companionAmberText = adaptive(light: "#A04100", dark: "#FF9F0A")

    /// Outlines and emphasis on the system background: navy in light, pale blue in dark
    /// (a navy outline on a dark row measured about 1.3:1 and vanished).
    static let companionEmphasis = adaptive(light: "#002147", dark: "#C9D6EA")
    /// Fill of prominent buttons (white label on it): navy in light, a lighter blue in dark.
    static let companionAction = adaptive(light: "#002147", dark: "#3B6EA5")

    /// A crossed-out option: its own fill and text rather than a faded copy of the live one
    /// (fading navy+white over a white page measured 2.2:1).
    static let companionEliminatedFill = adaptive(light: "#E6E8EC", dark: "#2A2D33")
    static let companionEliminatedText = adaptive(light: "#4A4F57", dark: "#B4B9C2")
}

/// Everything that makes one buzzer state look and read the way it does.
struct BuzzerStyle {
    enum Border { case dashed, solid, ring, outline, double }

    var fill: Color
    var foreground: Color
    var borderColor: Color
    var border: Border
    var symbol: String
    var title: String
    /// Spoken by VoiceOver; fuller than the on-screen title.
    var spokenLabel: String
    var spokenHint: String

    init(_ state: PlayerBuzzerState) {
        switch state {
        case .disabled:
            self = BuzzerStyle(
                fill: Color(hex: "#3F434B"), foreground: Color(hex: "#F2F3F5"),
                borderColor: Color(hex: "#C5C9D0"), border: .dashed,
                symbol: "lock.fill", title: "WAIT FOR HOST",
                spokenLabel: "Wait for host. Buzzers are closed.",
                spokenHint: "Pressing now costs you a short delay when buzzers open.")
        case .open:
            self = BuzzerStyle(
                fill: Color(hex: "#5CE8A0"), foreground: Color(hex: "#001A0B"),
                borderColor: Color(hex: "#001A0B"), border: .solid,
                symbol: "bell.fill", title: "BUZZ IN!",
                spokenLabel: "Buzz in. Buzzers are open.",
                spokenHint: "Double tap to buzz.")
        case .active:
            self = BuzzerStyle(
                fill: Color(hex: "#2347D9"), foreground: .white,
                borderColor: Color(hex: "#A9C0FF"), border: .ring,
                symbol: "mic.fill", title: "YOU'RE UP!",
                spokenLabel: "You're up! Say your answer out loud.",
                spokenHint: "")
        case .queued(let position):
            self = BuzzerStyle(
                fill: Color(hex: "#2B1D00"), foreground: Color(hex: "#FFC24D"),
                borderColor: Color(hex: "#FFC24D"), border: .outline,
                symbol: "clock.fill", title: "#\(position) IN LINE — WAIT",
                spokenLabel: "Number \(position) in line. Wait for your turn.",
                spokenHint: "")
        case .lockedOut:
            self = BuzzerStyle(
                fill: Color(hex: "#9B1C2B"), foreground: .white,
                borderColor: .white, border: .double,
                symbol: "xmark.octagon.fill", title: "LOCKED OUT",
                spokenLabel: "Locked out. You can't buzz on this clue.",
                spokenHint: "")
        }
    }

    private init(fill: Color, foreground: Color, borderColor: Color, border: Border,
                 symbol: String, title: String, spokenLabel: String, spokenHint: String) {
        self.fill = fill; self.foreground = foreground; self.borderColor = borderColor
        self.border = border; self.symbol = symbol; self.title = title
        self.spokenLabel = spokenLabel; self.spokenHint = spokenHint
    }
}
