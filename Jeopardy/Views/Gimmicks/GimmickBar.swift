//
//  GimmickBar.swift
//  Jeopardy
//
//  Created by Gusti Sandyaga Putra Wardhana on 03/09/26.
//


//
//  GimmickBar.swift
//  Jeopardy
//
//  Row of GimmickBadgeViews shown on a player's card. Owns the actual
//  activation logic:
//   - Phone-a-Friend is purely cosmetic — tapping it just marks it used.
//   - 50:50 requires the currently active clue to be multiple choice, not
//     yet revealed, and not already 50:50'd by someone else this clue; it
//     eliminates up to two wrong options in GameSession (shared, so every
//     player sees the result and the lock).
//

import SwiftUI
import JeopardyKit

struct GimmickBar: View {
    let player: PlayerState
    let activeClue: Clue?
    @Environment(GameSession.self) private var session

    var body: some View {
        HStack(spacing: 6) {
            ForEach(GimmickType.allCases) { gimmick in
                GimmickBadgeView(
                    gimmick: gimmick,
                    isUsed: player.hasUsed(gimmick),
                    isEnabled: reason(for: gimmick) == nil,
                    disabledReason: player.hasUsed(gimmick) ? nil : reason(for: gimmick)
                ) {
                    activate(gimmick)
                }
            }
        }
    }

    /// nil means "available". The rules themselves live in GameSession; this
    /// only forwards them so the tooltip can say *why* an icon is greyed out.
    private func reason(for gimmick: GimmickType) -> String? {
        session.unavailableReason(for: gimmick, playerID: player.id, clue: activeClue)
    }

    private func activate(_ gimmick: GimmickType) {
        switch gimmick {
        case .phoneAFriend:
            session.usePhoneAFriend(playerID: player.id)
        case .fiftyFifty:
            guard let activeClue else { return }
            session.useFiftyFifty(playerID: player.id, on: activeClue)
        }
    }
}
