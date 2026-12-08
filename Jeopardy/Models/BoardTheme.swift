//
//  BoardTheme.swift
//  Jeopardy
//
//  Which backdrop the board grid sits on. A user-facing accessibility
//  preference, sibling of BoardGridDensity.
//
//  - .parchment — the original light backdrop. High card/backdrop contrast
//                 (14.7:1), so the Hermann grid illusion is at its strongest
//                 in Comfortable density; Tight density is its main fix.
//  - .broadcast — a near-black navy backdrop like the TV set. Card/backdrop
//                 contrast drops to ~1.2:1, which weakens the illusion
//                 itself; cards get a thin outline so they stay visibly
//                 separate (WCAG 1.4.11). Opened tiles recede into the dark
//                 instead of turning into bright grey blocks.
//
//  Everything that varies with the theme lives here, so views ask the theme
//  rather than branching on it. Persisted via @AppStorage(BoardTheme.storageKey).
//

import SwiftUI

enum BoardTheme: String, CaseIterable, Identifiable {
    case parchment
    case broadcast

    static let storageKey = "boardTheme"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .parchment: return "Parchment"
        case .broadcast: return "Broadcast"
        }
    }

    var subtitle: String {
        switch self {
        case .parchment: return "Light backdrop"
        case .broadcast: return "Dark backdrop, like the TV set — weakest grid illusion"
        }
    }

    var icon: String {
        switch self {
        case .parchment: return "sun.max"
        case .broadcast: return "tv"
        }
    }

    var backdrop: Color {
        switch self {
        case .parchment: return .jeopardyBackground
        case .broadcast: return .jeopardyBroadcastBackdrop
        }
    }

    /// Text/icons drawn directly on the backdrop (e.g. the empty state).
    var primaryText: Color {
        switch self {
        case .parchment: return .black
        case .broadcast: return .jeopardyBroadcastText
        }
    }

    var secondaryText: Color {
        switch self {
        case .parchment: return Color.black.opacity(0.65)
        case .broadcast: return .jeopardyBroadcastSecondaryText
        }
    }

    /// Outline on active cards/headers. nil in Parchment, where the
    /// backdrop contrast already defines the edge.
    var cardEdge: Color? {
        switch self {
        case .parchment: return nil
        case .broadcast: return .jeopardyBroadcastEdge
        }
    }

    // MARK: Opened clue tile

    var openedFill: LinearGradient {
        let colors: [Color]
        switch self {
        case .parchment: colors = [.jeopardyOpenedTop, .jeopardyOpenedBottom]
        case .broadcast: colors = [.jeopardyBroadcastOpenedTop, .jeopardyBroadcastOpenedBottom]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var openedText: Color {
        switch self {
        case .parchment: return .jeopardyOpenedText
        case .broadcast: return .jeopardyBroadcastOpenedText
        }
    }

    var openedEdge: Color? {
        switch self {
        case .parchment: return nil
        case .broadcast: return .jeopardyBroadcastOpenedEdge
        }
    }

    // MARK: Final Jeopardy footer and player bar
    //
    // The strips under the board. Parchment keeps following the system
    // window color/light-dark mode (the Parchment backdrop is scoped to the
    // grid only — CLAUDE.md rule 5). Broadcast is a fixed dark navy, so the
    // whole screen reads as one dark set instead of a dark board over a light
    // strip. Controls inside a dark bar render with the dark color scheme.

    var barFill: Color {
        switch self {
        case .parchment: return Color(nsColor: .windowBackgroundColor)
        case .broadcast: return .jeopardyBroadcastBar
        }
    }

    var barText: Color {
        switch self {
        case .parchment: return .primary
        case .broadcast: return .jeopardyBroadcastText
        }
    }

    var barSecondaryText: Color {
        switch self {
        case .parchment: return .secondary
        case .broadcast: return .jeopardyBroadcastSecondaryText
        }
    }

    var playerCardFill: Color {
        switch self {
        case .parchment: return Color(nsColor: .windowBackgroundColor)
        case .broadcast: return .jeopardyBroadcastPlayerCard
        }
    }

    /// Outline on player cards. nil in Parchment (the drop shadow separates them).
    var playerCardEdge: Color? {
        switch self {
        case .parchment: return nil
        case .broadcast: return .jeopardyBroadcastEdge
        }
    }

    /// Outline + star on the card of the player who has board control ("Your Pick").
    /// Non-text boundary (WCAG 1.4.11, >= 3:1), measured against the card it sits on:
    /// Parchment gold #7A5A00 on #FFFFFF 6.4 / on #ECECEC 5.4, dark #FFD60A on #2B2B2B 10.0;
    /// Broadcast saffron #E8B923 on #14283F 8.1 (on the bar #0A1A2E 9.5). The words in the
    /// badge stay primary text (13-16.8:1), so the state never rides on this colour alone.
    var boardControlAccent: Color {
        switch self {
        case .parchment: return .jeopardyGold
        case .broadcast: return .jeopardyAccent
        }
    }

    /// nil = follow the system.
    var barColorScheme: ColorScheme? {
        switch self {
        case .parchment: return nil
        case .broadcast: return .dark
        }
    }

    // MARK: Clue screen, Host controls and the Host pill
    //
    // The clue screen is where the Host spends the game, so under Broadcast it
    // is the same dark set as the board and the bars (it used to be a bright
    // system window between a dark board and a dark player bar). Parchment is
    // unchanged: it follows the system window colour. ContentView also asks
    // the window for `barColorScheme`, so the toolbar title/icons and every
    // system control turn light-on-dark with it.

    var clueScreenFill: Color {
        switch self {
        case .parchment: return Color(nsColor: .windowBackgroundColor)
        case .broadcast: return .jeopardyBroadcastBackdrop
        }
    }

    /// The card the Host's phone controls sit in (Gestalt common region).
    var controlPanelFill: Color {
        switch self {
        case .parchment: return Color.primary.opacity(0.04)
        case .broadcast: return .jeopardyBroadcastPlayerCard
        }
    }

    /// nil in Parchment: the tint separates the card. Broadcast needs the
    /// outline (3:1 boundary rule) because the card is only 1.1:1 off the backdrop.
    var controlPanelEdge: Color? {
        switch self {
        case .parchment: return nil
        case .broadcast: return .jeopardyBroadcastEdge
        }
    }

    /// Toolbar "Host" pill. Opaque in Broadcast (a translucent tint over a
    /// translucent toolbar has no fixed backdrop to measure against).
    func hostPillFill(hosting: Bool) -> Color {
        switch self {
        case .parchment: return hosting ? Color.jeopardyCorrect.opacity(0.18) : Color.primary.opacity(0.07)
        case .broadcast: return .jeopardyBroadcastPlayerCard
        }
    }

    func hostPillEdge(hosting: Bool) -> Color {
        switch self {
        case .parchment: return hosting ? .jeopardyCorrect : .secondary
        case .broadcast: return hosting ? .jeopardyCorrect : .jeopardyBroadcastSecondaryText
        }
    }

    // MARK: Completed category header

    var completedFill: LinearGradient {
        let colors: [Color]
        switch self {
        case .parchment: colors = [.jeopardyCompletedTop, .jeopardyCompletedBottom]
        case .broadcast: colors = [.jeopardyBroadcastCompletedTop, .jeopardyBroadcastCompletedBottom]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

extension View {
    /// Forces the theme's color scheme on a footer/bar subtree (Broadcast =
    /// dark) so system controls and adaptive tokens inside it match its fill.
    @ViewBuilder
    func barColorScheme(of theme: BoardTheme) -> some View {
        if let scheme = theme.barColorScheme {
            self.environment(\.colorScheme, scheme)
        } else {
            self
        }
    }
}
