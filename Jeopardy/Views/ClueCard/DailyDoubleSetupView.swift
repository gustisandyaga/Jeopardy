//
//  DailyDoubleSetupView.swift
//  Jeopardy
//
//  The Host's Daily Double setup: who answers and for how much. It sits at the top of the
//  phone-controls card on a Daily Double clue. Once assigned, that player's phone shows
//  "You're Up!" with the wager and everyone else's phone shows who is answering for how much.
//
//  Design notes
//   - Error prevention (Nielsen #5): the wager field is validated against the player's range
//     ($5 up to the larger of their score and the highest board value) before Assign enables,
//     and the limit is shown as text next to the field, not only after a mistake.
//   - Match with the real world / flexibility (#2, #7): the player starts on whoever has board
//     control, which is who actually found the Daily Double, and the wager starts at the clue's
//     board value; both can be changed in one step.
//   - Visibility of status (#1): after assigning, the card shows a plain summary
//     ("Ann is answering for $500") with Change and Clear, so it's obvious it took effect.
//   - Not colour alone (WCAG 1.4.1): an out-of-range wager has a symbol and words.
//

import SwiftUI
import JeopardyKit

struct DailyDoubleSetupView: View {
    let clue: Clue
    let theme: BoardTheme

    @Environment(GameSession.self) private var session

    @State private var selectedPlayerID: UUID?
    @State private var wager: Int?
    @State private var isChanging = false

    private var assigned: PlayerState? {
        session.dailyDoublePlayerID.flatMap { session.player($0) }
    }

    private var range: ClosedRange<Int>? {
        selectedPlayerID.flatMap { session.dailyDoubleWagerRange(for: $0) }
    }

    private var wagerIsValid: Bool {
        guard let range, let wager else { return false }
        return range.contains(wager)
    }

    private func dollars(_ value: Int) -> String { "$\(value)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text("Daily Double").font(.headline)
            } icon: {
                Image(systemName: "2.circle.fill").foregroundStyle(Color.jeopardyGold)
            }
            .accessibilityAddTraits(.isHeader)

            if session.players.isEmpty {
                Text("Add a player to assign this Daily Double.").font(.callout)
            } else if let assigned, let amount = session.dailyDoubleWager, !isChanging {
                assignedSummary(player: assigned, amount: amount)
            } else {
                form
            }
        }
        .onAppear(perform: prepare)
        .onChange(of: clue.id) { _, _ in
            isChanging = false
            prepare()
        }
        .onChange(of: selectedPlayerID) { _, _ in clampWager() }
    }

    // MARK: Assigned

    @ViewBuilder
    private func assignedSummary(player: PlayerState, amount: Int) -> some View {
        Label {
            Text("\(player.name) is answering for \(dollars(amount))").font(.callout.weight(.semibold))
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.jeopardyCorrect)
        }
        .accessibilityElement(children: .combine)

        if !session.isAnswerRevealed {
            HStack(spacing: 8) {
                Button("Change…") {
                    selectedPlayerID = player.id
                    wager = amount
                    isChanging = true
                }
                .help("Pick a different player or wager. Any penalty already applied is refunded.")
                Button("Clear") {
                    session.clearDailyDouble()
                    prepare()
                }
                .help("Take the assignment back. Phones go back to waiting for you.")
            }
        }
    }

    // MARK: Form

    @ViewBuilder
    private var form: some View {
        HStack(spacing: 10) {
            Picker("Player", selection: $selectedPlayerID) {
                ForEach(session.players) { player in
                    Text(player.name).tag(Optional(player.id))
                }
            }
            .frame(maxWidth: 220)

            TextField("Wager", value: $wager, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
                .accessibilityLabel("Daily Double wager")
        }

        if let range {
            if wager != nil, !wagerIsValid {
                Label("Wager must be \(dollars(range.lowerBound))–\(dollars(range.upperBound))",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
            } else {
                Text("Allowed: \(dollars(range.lowerBound))–\(dollars(range.upperBound))")
                    .font(.callout)
                    .foregroundStyle(theme.barSecondaryText)
            }
        }

        HStack(spacing: 8) {
            Button {
                guard let selectedPlayerID, let wager else { return }
                if session.assignDailyDouble(playerID: selectedPlayerID, wager: wager) {
                    isChanging = false
                }
            } label: {
                Label(session.dailyDoublePlayerID == nil ? "Assign to Player" : "Update", systemImage: "person.fill.checkmark")
            }
            .buttonStyle(.borderedProminent)
            .disabled(!wagerIsValid)
            .help("Send the wager to every phone. The chosen player's phone shows \"You're Up!\".")

            if isChanging {
                Button("Cancel") { isChanging = false }
            }
        }
    }

    // MARK: Defaults

    /// Pre-select the player who found the Daily Double (board control) and the clue's value.
    private func prepare() {
        selectedPlayerID = session.dailyDoublePlayerID
            ?? session.boardControllerPlayerID.flatMap { session.player($0) }?.id
            ?? session.players.first?.id
        wager = session.dailyDoubleWager ?? clue.points
        clampWager()
    }

    private func clampWager() {
        guard let range, let current = wager else { return }
        if !range.contains(current) {
            wager = min(max(current, range.lowerBound), range.upperBound)
        }
    }
}
