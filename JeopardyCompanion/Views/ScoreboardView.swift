//
//  ScoreboardView.swift
//  JeopardyCompanion
//
//  What the phone shows between clues: your score and rank, your lifelines, the
//  other players, and a collapsible overview of the board. High contrast
//  (white / saffron on navy) because a player glances at it from arm's length.
//
//  Lifeline pills say Ready / Used in words with a symbol, and a used one is
//  dashed and struck through, so the state doesn't depend on colour.
//

import SwiftUI
import JeopardyKit

struct ScoreboardView: View {
    let store: PlayerSessionStore
    @State private var showsBoard = false

    var body: some View {
        ScreenScroll {
            VStack(spacing: 16) {
                if store.iHaveBoardControl && store.snapshot?.phase == .board { yourTurnBanner }
                scoreCard
                lifelines
                waitingLine
                if let players = store.snapshot?.players, !players.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Players").font(.headline).accessibilityAddTraits(.isHeader)
                        LeaderboardView(players: players, myID: store.myID)
                    }
                }
                miniBoard
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .onChange(of: store.iHaveBoardControl) { _, mine in
            if mine && store.snapshot?.phase == .board {
                Haptics.confirm()
                AccessibilityNotification.Announcement("Your turn to pick a clue.").post()
            }
        }
    }

    // MARK: - Your turn

    /// Nielsen #1 (status): the one thing this screen can tell you that changes what you do next.
    /// Navy on saffron is 8.71:1 (Lc 66, large bold text: target Lc 60), and it carries a star and
    /// words, so it never depends on the colour. Placed first so it is seen before anything else.
    private var yourTurnBanner: some View {
        Label("Your Turn to Pick a Clue", systemImage: "star.fill")
            .font(.title2.weight(.heavy))
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.companionNavy)
            .frame(maxWidth: .infinity, minHeight: 56)
            .padding(.vertical, 10).padding(.horizontal, 14)
            .background(Color.companionSaffron, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Your turn to pick a clue")
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Score card

    private var scoreCard: some View {
        VStack(spacing: 6) {
            Text((store.me?.name ?? store.playerName).uppercased())
                .font(.subheadline.weight(.bold))
                .foregroundStyle(Color.companionOnNavySecondary)
            Text(dollars(store.me?.score ?? 0))
                .font(.system(size: 64, weight: .heavy, design: .rounded).monospacedDigit())
                .minimumScaleFactor(0.5).lineLimit(1)
                .foregroundStyle(Color.companionSaffron)
            if let rank = store.rank {
                Label("\(ordinal(rank)) of \(store.playerCount)", systemImage: rank == 1 ? "trophy.fill" : "number")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24).padding(.horizontal, 16)
        .background(Color.companionNavy, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your score \(dollars(store.me?.score ?? 0))" + (store.rank.map { ", \(ordinal($0)) of \(store.playerCount)" } ?? ""))
    }

    // MARK: - Lifelines

    private var lifelines: some View {
        HStack(spacing: 10) {
            pill(.fiftyFifty, used: store.me?.usedFiftyFifty ?? false)
            pill(.phoneAFriend, used: store.me?.usedPhoneAFriend ?? false)
        }
    }

    private func pill(_ gimmick: GimmickType, used: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: used ? "xmark.circle" : "checkmark.circle.fill").accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(gimmick.title).font(.subheadline.weight(.bold)).strikethrough(used)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Text(used ? "Used" : "Ready").font(.caption.weight(.semibold))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(used ? Color.companionEliminatedText : .white)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
        .background(used ? Color.companionEliminatedFill : Color.companionNavyRaised, in: Capsule())
        .overlay(Capsule().strokeBorder(used ? Color.companionEliminatedText : .clear,
                                        style: StrokeStyle(lineWidth: 1.5, dash: used ? [6, 4] : [])))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(gimmick.title), \(used ? "used" : "ready")")
    }

    private var waitingLine: some View {
        Label(waitingText, systemImage: "hourglass")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private var waitingText: String {
        if store.iHaveBoardControl && store.snapshot?.phase == .board { return "Tell the Host which category and value you want." }
        if let name = store.boardControllerName { return "\(name) picks the next clue." }
        return store.snapshot?.phase == .lobby ? "Waiting for the Host to load a board." : "Waiting for the Host to pick the next clue."
    }

    // MARK: - Mini board

    @ViewBuilder
    private var miniBoard: some View {
        if let categories = store.snapshot?.categories, !categories.isEmpty {
            DisclosureGroup(isExpanded: $showsBoard) {
                MiniBoardView(categories: categories).padding(.top, 8)
            } label: {
                Label("Board overview", systemImage: "square.grid.3x3.fill").font(.headline)
            }
            .padding(14)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// Columns = categories, rows = values; a played tile shows a check instead of its value.
struct MiniBoardView: View {
    let categories: [CategoryDTO]
    @Environment(\.rendersStatically) private var rendersStatically

    var body: some View {
        if rendersStatically { columns } else {
            ScrollView(.horizontal, showsIndicators: false) { columns }
        }
    }

    private var columns: some View {
            HStack(alignment: .top, spacing: 8) {
                ForEach(categories) { category in
                    VStack(spacing: 6) {
                        Text(category.title)
                            .font(.caption.weight(.bold)).lineLimit(2).multilineTextAlignment(.center)
                            .frame(width: 84, height: 36)
                            .foregroundStyle(.white)
                            .background(Color.companionNavy, in: RoundedRectangle(cornerRadius: 8))
                        ForEach(category.clues) { tile in
                            Group {
                                if tile.isOpened {
                                    Label(dollars(tile.pointValue), systemImage: "checkmark")
                                        .labelStyle(.titleAndIcon).strikethrough()
                                        .foregroundStyle(Color.companionEliminatedText)
                                } else {
                                    Text(dollars(tile.pointValue)).foregroundStyle(.white)
                                }
                            }
                            .font(.caption.weight(.bold).monospacedDigit())
                            .frame(width: 84, height: 34)
                            .background(tile.isOpened ? Color.companionEliminatedFill : Color.companionNavyRaised,
                                        in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel(for: category))
                }
            }
    }

    private func accessibilityLabel(for category: CategoryDTO) -> String {
        let parts = category.clues.map { "\(dollars($0.pointValue)) \($0.isOpened ? "played" : "available")" }
        return "\(category.title): " + parts.joined(separator: ", ")
    }
}
