//
//  SummaryView.swift
//  JeopardyCompanion
//
//  Game over: a podium for the top three and the full ranking. Places are
//  written out ("1st") and marked with a medal symbol; heights differ too, so
//  it reads without colour.
//

import SwiftUI
import JeopardyKit

struct SummaryView: View {
    let store: PlayerSessionStore

    private var players: [PlayerState] { store.finalPlayers ?? store.snapshot?.players ?? [] }
    private var ranked: [PlayerState] { players.rankedByScore }

    private func rank(of player: PlayerState) -> Int {
        1 + players.filter { $0.score > player.score }.count
    }

    var body: some View {
        ScreenScroll {
            VStack(spacing: 20) {
                Text("Game over").font(.largeTitle.weight(.heavy)).accessibilityAddTraits(.isHeader)

                if let me = players.first(where: { $0.id == store.myID }) {
                    Text("You finished \(ordinal(rank(of: me))) with \(dollars(me.score))")
                        .font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                }

                podium

                LeaderboardView(players: players, myID: store.myID)

                Button { store.leave() } label: {
                    Text("Leave game").font(.headline).frame(maxWidth: .infinity, minHeight: 52)
                }
                .buttonStyle(.borderedProminent).tint(Color.companionAction)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .onAppear { AccessibilityNotification.Announcement("Game over.").post() }
    }

    /// 2nd - 1st - 3rd, like a real podium.
    private var podium: some View {
        let top = Array(ranked.prefix(3))
        let order: [Int] = top.count == 3 ? [1, 0, 2] : Array(top.indices)
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(order, id: \.self) { index in
                let player = top[index]
                let place = rank(of: player)
                VStack(spacing: 6) {
                    Image(systemName: place == 1 ? "trophy.fill" : "medal.fill")
                        .font(.title).foregroundStyle(Color.companionSaffron).accessibilityHidden(true)
                    Text(player.name).font(.subheadline.weight(.bold)).lineLimit(1)
                    Text(dollars(player.score)).font(.subheadline.monospacedDigit())
                    Text(ordinal(place)).font(.title2.weight(.heavy))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .frame(minHeight: place == 1 ? 170 : (place == 2 ? 140 : 118), alignment: .top)
                .background(Color.companionNavy, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(player.id == store.myID ? Color.companionSaffron : .clear, lineWidth: 4))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(ordinal(place)), \(player.name)\(player.id == store.myID ? ", you" : ""), \(dollars(player.score))")
            }
        }
    }
}
