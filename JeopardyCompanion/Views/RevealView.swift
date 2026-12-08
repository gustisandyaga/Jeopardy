//
//  RevealView.swift
//  JeopardyCompanion
//
//  After the Host reveals: the official answer and what it did to your score.
//  The score change is measured against your score when the clue first
//  appeared (`PlayerSessionStore.scoreDelta`), because the Host adjusts scores
//  by hand after revealing; it updates live as they do.
//
//  Right/wrong is always a word plus a symbol plus a colour (WCAG 1.4.1).
//

import SwiftUI
import JeopardyKit

struct RevealView: View {
    let store: PlayerSessionStore
    let clue: CluePromptDTO
    let revealed: RevealedAnswerDTO

    private var isFinal: Bool { store.snapshot?.phase == .finalJeopardy }
    private var myPick: Int? {
        revealed.choiceIndexByPlayer[store.myID ?? UUID()] ?? store.snapshot?.mySubmittedChoiceIndex
    }

    var body: some View {
        ScreenScroll {
            VStack(spacing: 16) {
                ClueHeaderView(clue: clue, isDailyDouble: store.activeClueIsDailyDouble)

                VStack(spacing: 8) {
                    Text("ANSWER")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color.companionOnNavySecondary)
                    if let correct = revealed.correctChoiceIndex {
                        Text(choiceLetter(correct))
                            .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                            .foregroundStyle(Color.companionSaffron)
                    }
                    Text(revealed.answer)
                        .font(.system(.title, design: .serif).weight(.bold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity)
                .padding(20)
                .background(Color.companionNavyRaised, in: RoundedRectangle(cornerRadius: 20))
                .accessibilityElement(children: .combine)

                resultCard
                scoreCard

                if let players = store.snapshot?.players, !players.isEmpty {
                    LeaderboardView(players: players, myID: store.myID)
                }

                Label("Waiting for the Host to pick the next clue.", systemImage: "hourglass")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .onAppear {
            AccessibilityNotification.Announcement("Answer revealed: \(revealed.answer)").post()
        }
    }

    // MARK: - Pieces

    @ViewBuilder
    private var resultCard: some View {
        if isFinal, let result = store.me?.finalResult {
            verdict(correct: result == .correct,
                    text: result == .correct ? "Correct" : "Incorrect")
        } else if let correct = revealed.correctChoiceIndex {
            if let pick = myPick, clue.choices.indices.contains(pick) {
                verdict(correct: pick == correct,
                        text: pick == correct ? "You picked \(choiceLetter(pick)): correct"
                                              : "You picked \(choiceLetter(pick)): incorrect")
            } else {
                Label("You didn't pick an answer.", systemImage: "minus.circle.fill")
                    .font(.headline).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func verdict(correct: Bool, text: String) -> some View {
        Label(text, systemImage: correct ? "checkmark.circle.fill" : "xmark.circle.fill")
            .font(.title3.weight(.bold))
            .labelStyle(StatusLabelStyle(tint: correct ? .companionCorrect : .companionIncorrect))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
            .accessibilityElement(children: .combine)
    }

    private var scoreCard: some View {
        let delta = store.scoreDelta
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your score").font(.subheadline).foregroundStyle(.secondary)
                Text(dollars(store.me?.score ?? 0)).font(.title.weight(.heavy).monospacedDigit())
            }
            Spacer()
            if let delta {
                Label(delta == 0 ? "No change" : signedDollars(delta),
                      systemImage: delta > 0 ? "arrow.up.right" : (delta < 0 ? "arrow.down.right" : "equal"))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .labelStyle(StatusLabelStyle(tint: delta > 0 ? .companionCorrect : (delta < 0 ? .companionIncorrect : .secondary)))
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your score \(dollars(store.me?.score ?? 0))"
                            + (delta.map { $0 == 0 ? ", no change" : ", \($0 > 0 ? "up" : "down") \(dollars(abs($0)))" } ?? ""))
    }
}
