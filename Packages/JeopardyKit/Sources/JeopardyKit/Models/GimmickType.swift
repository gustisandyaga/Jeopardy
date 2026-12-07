//
//  GimmickType.swift
//  JeopardyKit
//
//  A "gimmick" is a game-show style power-up a player can use once per game
//  (Phone-a-Friend, 50:50, ...). It lives in the package because `PlayerState`
//  tracks which ones are used and `ClientMessage.useGimmick` names one. The
//  SwiftUI tint is NOT here (the package has no UI dependency); the macOS app
//  adds it in an extension (Jeopardy/Models/GimmickType.swift).
//
//  A new case needs: one flag on PlayerState and a case in its `hasUsed` /
//  `setUsed` switches; everything else picks it up through `allCases`.
//

import Foundation

public enum GimmickType: String, CaseIterable, Identifiable, Codable, Sendable {
    case phoneAFriend
    case fiftyFifty

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .phoneAFriend: return "Phone-a-Friend"
        case .fiftyFifty: return "50:50"
        }
    }

    /// Shown in the hover tooltip on that player's icon.
    public var description: String {
        switch self {
        case .phoneAFriend:
            return "This player can call a friend outside the app for help. The Host just marks it used here — the actual call happens off-app."
        case .fiftyFifty:
            return "On a multiple-choice clue, removes two incorrect options, leaving the correct answer and one wrong option."
        }
    }

    /// SF Symbol name.
    public var icon: String {
        switch self {
        case .phoneAFriend: return "phone.circle.fill"
        case .fiftyFifty: return "scissors.circle.fill"
        }
    }
}
