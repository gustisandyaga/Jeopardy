//
//  LeaderboardView.swift
//  JeopardyCompanion
//
//  Players ranked by score. The viewer's own row is marked with the word "You"
//  and a heavier outline, not just a colour (WCAG 1.4.1). Shared by the
//  scoreboard, the reveal screen and the final summary.
//

import SwiftUI
import JeopardyKit

struct LeaderboardView: View {
    let players: [PlayerState]
    let myID: UUID?

    private var ranked: [(rank: Int, player: PlayerState)] {
        let sorted = players.rankedByScore
        return sorted.map { player in (1 + sorted.filter { $0.score > player.score }.count, player) }
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(ranked, id: \.player.id) { entry in
                let isMe = entry.player.id == myID
                HStack(spacing: 12) {
                    Text(ordinal(entry.rank))
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .frame(width: 44, alignment: .leading)
                    Text(entry.player.name)
                        .font(.body.weight(isMe ? .bold : .regular))
                        .lineLimit(1)
                    if isMe { Text("You").font(.caption.weight(.heavy)).padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Color.companionNavy, in: Capsule()).foregroundStyle(.white) }
                    if !entry.player.isConnected {
                        Image(systemName: "wifi.slash").foregroundStyle(.secondary)
                            .accessibilityLabel("offline")
                    }
                    Spacer(minLength: 8)
                    Text(dollars(entry.player.score))
                        .font(.body.weight(.bold).monospacedDigit())
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isMe ? Color.companionEmphasis : .clear, lineWidth: 2.5))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(ordinal(entry.rank)), \(entry.player.name)\(isMe ? ", you" : ""), \(dollars(entry.player.score))")
            }
        }
    }
}
