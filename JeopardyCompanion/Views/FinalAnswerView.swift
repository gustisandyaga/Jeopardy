//
//  FinalAnswerView.swift
//  JeopardyCompanion
//
//  Final Jeopardy, step 2: the clue is visible and the player answers
//  privately, either by picking an option (when the clue has choices) or by
//  typing. Other players see only THAT you locked in, never what (the Host
//  strips it from their snapshots). An answer can be replaced until the Host
//  reveals.
//

import SwiftUI
import JeopardyKit

struct FinalAnswerView: View {
    let store: PlayerSessionStore
    let clue: CluePromptDTO

    @State private var draft = ""
    @FocusState private var focused: Bool

    private var me: PlayerState? { store.me }
    private var hasChoices: Bool { !clue.choices.isEmpty }
    private var submittedChoice: Int? { me?.finalSelectedChoiceIndex }
    private var submittedText: String? { me?.finalTextAnswer }
    private var lockedInCount: Int { store.snapshot?.lockedInPlayerIDs.count ?? 0 }

    var body: some View {
        ScreenScroll {
            VStack(spacing: 14) {
                ClueHeaderView(clue: clue, isDailyDouble: false)

                if let wager = me?.finalWager {
                    Label("Your wager: \(dollars(wager))", systemImage: "banknote.fill")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }

                if hasChoices { choices } else { typedAnswer }

                Label("\(lockedInCount) of \(store.playerCount) players locked in. Nobody can see your answer.",
                      systemImage: "lock.shield.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { if let submittedText, draft.isEmpty { draft = submittedText } }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = false }
            }
        }
    }

    private var choices: some View {
        VStack(spacing: 10) {
            ForEach(clue.choices.indices, id: \.self) { index in
                Button {
                    Haptics.confirm()
                    store.submitFinalAnswer(choiceIndex: index)
                } label: {
                    HStack(spacing: 14) {
                        Text(choiceLetter(index))
                            .font(.title2.weight(.heavy))
                            .frame(width: 44, height: 44)
                            .background(.white.opacity(0.16), in: Circle())
                            .accessibilityHidden(true)
                        Text(clue.choices[index])
                            .font(.title3.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        if submittedChoice == index {
                            Image(systemName: "checkmark.circle.fill").font(.title2).accessibilityHidden(true)
                        }
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, minHeight: 68)
                    .background(Color.companionNavyRaised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(submittedChoice == index ? Color.companionSaffron : .clear, lineWidth: 5))
                }
                .buttonStyle(.plain)
                .disabled(!store.isLive)
                .accessibilityLabel("\(choiceLetter(index)). \(clue.choices[index])")
                .accessibilityValue(submittedChoice == index ? "Selected" : "")
                .accessibilityAddTraits(submittedChoice == index ? .isSelected : [])
            }
            if let submittedChoice {
                Label("Locked in: \(choiceLetter(submittedChoice)). You can change it until the Host reveals.",
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.companionCorrect)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var typedAnswer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Your answer").font(.title3.weight(.bold))
            TextField("Type your answer", text: $draft, axis: .vertical)
                .lineLimit(2...5)
                .textInputAutocapitalization(.sentences)
                .focused($focused)
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.secondary.opacity(0.5), lineWidth: 1.5))
                .onChange(of: draft) { _, new in if new.count > 500 { draft = String(new.prefix(500)) } }

            let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            Button {
                if store.submitFinalAnswer(text: draft) {
                    focused = false
                    Haptics.confirm()
                    AccessibilityNotification.Announcement("Answer locked in.").post()
                }
            } label: {
                Text(submittedText == nil ? "Lock in answer" : "Replace answer")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.companionAction)
            .disabled(trimmed.isEmpty || !store.isLive)

            if let submittedText {
                Label("Locked in: \u{201C}\(submittedText)\u{201D}. You can replace it until the Host reveals.",
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.companionCorrect)
            } else if trimmed.isEmpty {
                Text("Type an answer to enable the button.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}
