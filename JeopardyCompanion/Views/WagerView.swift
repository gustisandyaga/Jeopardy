//
//  WagerView.swift
//  JeopardyCompanion
//
//  Wager entry for Final Jeopardy. (A Daily Double wager is set by the Host and
//  shown by `DailyDoubleBanner`; the phone never asks for it.)
//
//  Error prevention (Nielsen #5): the field only accepts digits, the allowed
//  range is stated up front, the button says what is wrong instead of silently
//  disabling, and "Minimum" / "Maximum" shortcuts mean nobody has to type
//  to make the two common wagers.
//
//  Bounds, as the Host enforces them: $0 ... max(score, 0).
//

import SwiftUI
import JeopardyKit

struct WagerView: View {
    let store: PlayerSessionStore
    let request: PlayerSessionStore.WagerRequest
    let clue: CluePromptDTO

    @State private var text = ""
    @FocusState private var focused: Bool

    private var amount: Int? { Int(text.filter(\.isNumber)) }
    private var isValid: Bool { amount.map { request.range.contains($0) } ?? false }
    private var title: String { "Final Jeopardy" }

    var body: some View {
        ScreenScroll {
            VStack(spacing: 16) {
                ClueHeaderView(clue: clue, isDailyDouble: false)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Place your wager")
                        .font(.title2.weight(.bold))
                    Text(rangeText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        Text("$").font(.largeTitle.weight(.bold)).accessibilityHidden(true)
                        TextField("Amount", text: $text)
                            .font(.largeTitle.weight(.bold).monospacedDigit())
                            .keyboardType(.numberPad)
                            .focused($focused)
                            .onChange(of: text) { _, new in
                                let digits = String(new.filter(\.isNumber).prefix(9))
                                if digits != new { text = digits }
                            }
                            .accessibilityLabel("Wager amount in dollars")
                    }
                    .padding(14)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(isOutOfRange ? Color.companionIncorrect : Color.secondary.opacity(0.5),
                                      lineWidth: isOutOfRange ? 3 : 1.5))

                    if isOutOfRange {
                        Label("That's outside \(dollars(request.range.lowerBound)) to \(dollars(request.range.upperBound)).",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .labelStyle(StatusLabelStyle(tint: .companionIncorrect))
                    }

                    if request.range.lowerBound != request.range.upperBound {
                        HStack(spacing: 10) {
                            quick("Minimum \(dollars(request.range.lowerBound))", request.range.lowerBound)
                            quick("Maximum \(dollars(request.range.upperBound))", request.range.upperBound)
                        }
                    }

                    Button {
                        guard let amount, store.submitWager(amount) else { return }
                        focused = false
                        Haptics.confirm()
                        AccessibilityNotification.Announcement("Wager \(dollars(amount)) locked in.").post()
                    } label: {
                        Text(request.currentWager == nil ? "Lock in wager" : "Change wager")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color.companionAction)
                    .disabled(!isValid || !store.isLive)
                }
                .padding(16)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 20))

                if let locked = request.currentWager {
                    Label("Wager locked in: \(dollars(locked)). You can change it until the Host moves on.",
                          systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.companionCorrect)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                        .accessibilityElement(children: .combine)
                }

                Text("Other players can't see your wager until the Host checks your answer.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { if let current = request.currentWager, text.isEmpty { text = String(current) } }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focused = false }
            }
        }
    }

    private var isOutOfRange: Bool { amount != nil && !isValid }

    private var rangeText: String {
        let score = store.me?.score ?? 0
        if request.range.upperBound == 0 {
            return "Your score is \(dollars(score)), so the only wager is $0. You still get to answer."
        }
        return "\(title): between \(dollars(request.range.lowerBound)) and \(dollars(request.range.upperBound)). Your score is \(dollars(score))."
    }

    private func quick(_ label: String, _ value: Int) -> some View {
        Button(label) { text = String(value) }
            .buttonStyle(.bordered)
            .tint(Color.companionInfo)
            .frame(maxWidth: .infinity, minHeight: 44)
    }
}
