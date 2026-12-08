//
//  ChoiceView.swift
//  JeopardyCompanion
//
//  A multiple-choice clue: 2-4 large answer buttons instead of the buzzer.
//
//  - A pick can be changed until the Host reveals (the Host allows it: nobody
//    else's pick is visible, so waiting gains nothing). The screen says so
//    (Nielsen #1 visibility, #3 user control).
//  - Options crossed out for this player (the Host's crossings plus their own
//    50:50) stay on screen, dimmed, struck through, marked with an X and not
//    selectable: state is word + symbol + dimming, never dimming alone.
//  - 50:50 is once per game, so it asks first (Nielsen #5 error prevention).
//

import SwiftUI
import JeopardyKit

struct ChoiceView: View {
    let store: PlayerSessionStore
    let clue: CluePromptDTO

    @State private var confirmsFiftyFifty = false

    private var pick: Int? { store.snapshot?.mySubmittedChoiceIndex ?? store.optimisticChoice }
    private var role: PlayerSessionStore.DailyDoubleRole { store.dailyDoubleRole }

    /// A Daily Double someone else answers (or nobody yet): the options stay readable but can't be picked.
    private var isLockedByDailyDouble: Bool {
        switch role {
        case .other, .waitingForHost: return true
        case .none, .you: return false
        }
    }

    var body: some View {
        ScreenScroll {
            VStack(spacing: 14) {
                ClueHeaderView(clue: clue, isDailyDouble: store.activeClueIsDailyDouble)
                DailyDoubleBanner(role: role)

                statusLine

                VStack(spacing: 10) {
                    ForEach(clue.choices.indices, id: \.self) { index in
                        ChoiceButton(
                            letter: choiceLetter(index), text: clue.choices[index],
                            isSelected: pick == index,
                            isEliminated: clue.eliminatedChoiceIndices.contains(index),
                            isLocked: isLockedByDailyDouble
                        ) {
                            Haptics.confirm()
                            store.submitChoice(index)
                        }
                    }
                }

                fiftyFifty
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .confirmationDialog("Use 50:50?", isPresented: $confirmsFiftyFifty, titleVisibility: .visible) {
            Button("Remove two wrong answers") { Haptics.confirm(); store.useFiftyFifty() }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("You only get one 50:50 per game.")
        }
    }

    private var statusLine: some View {
        Group {
            if isLockedByDailyDouble {
                Label("This Daily Double isn't yours, so the options are locked.", systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            } else if let pick, clue.choices.indices.contains(pick) {
                Label("Locked in: \(choiceLetter(pick)). You can change it until the Host reveals.",
                      systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Color.companionCorrect)
            } else {
                Label("Pick an answer. You can change it until the Host reveals.", systemImage: "hand.tap.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.subheadline.weight(.semibold))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var fiftyFifty: some View {
        if isLockedByDailyDouble {
            EmptyView()
        } else if store.me?.usedFiftyFifty == true {
            Label("50:50 used", systemImage: "scissors")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 52)
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(Color.secondary, style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        } else {
            Button {
                confirmsFiftyFifty = true
            } label: {
                Label("Use 50:50", systemImage: "scissors")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.companionInfo)
            .disabled(!store.canUseFiftyFifty)
            .accessibilityHint("Removes two wrong answers. One use per game, and only before you pick.")
            if pick != nil {
                // Say why it is greyed out (Nielsen #1, #9) instead of leaving a dead button.
                Text("50:50 is only available before you pick an answer.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

private struct ChoiceButton: View {
    let letter: String
    let text: String
    let isSelected: Bool
    let isEliminated: Bool
    var isLocked = false
    let action: () -> Void

    var body: some View {
        Button(action: { if !isEliminated && !isLocked { action() } }) {
            HStack(spacing: 14) {
                Text(letter)
                    .font(.title2.weight(.heavy))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.16), in: Circle())
                    .accessibilityHidden(true)
                Text(text)
                    .font(.title3.weight(.semibold))
                    .strikethrough(isEliminated)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if isEliminated {
                    Image(systemName: "xmark.circle.fill").font(.title2).accessibilityHidden(true)
                } else if isLocked {
                    Image(systemName: "lock.fill").font(.title3).accessibilityHidden(true)
                } else if isSelected {
                    Image(systemName: "checkmark.circle.fill").font(.title2).accessibilityHidden(true)
                }
            }
            .foregroundStyle(isEliminated ? Color.companionEliminatedText : .white)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(isEliminated ? Color.companionEliminatedFill : Color.companionNavyRaised,
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isEliminated ? Color.companionEliminatedText : (isSelected ? Color.companionSaffron : .clear),
                                  style: StrokeStyle(lineWidth: isEliminated ? 2 : 5, dash: isEliminated ? [8, 6] : [])))
        }
        .buttonStyle(.plain)
        // Not `.disabled`: that would fade the row below the contrast of its own
        // "crossed out" colours. The store ignores a pick of a removed option anyway.
        .accessibilityLabel("\(letter). \(text)")
        .accessibilityValue(isEliminated ? "Removed by 50:50" : (isLocked ? "Locked" : (isSelected ? "Selected" : "")))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
