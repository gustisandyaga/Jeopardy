//
//  BuzzerView.swift
//  JeopardyCompanion
//
//  A free-response clue: the clue card plus the giant buzzer. Owns the
//  phone-side effects of buzzer changes (haptics, VoiceOver announcements).
//
//  Layout: the clue card scrolls in its own region (a long question must not
//  push the buzzer off screen); the buzzer takes the rest, and in landscape the
//  two sit side by side. Fitts's Law: the target is as big as the space allows.
//

import SwiftUI
import JeopardyKit

struct BuzzerView: View {
    let store: PlayerSessionStore
    let clue: CluePromptDTO

    @State private var showsTooEarly = false
    @State private var tooEarlyTask: Task<Void, Never>?

    private var state: PlayerBuzzerState { store.myBuzzerState }
    private var role: PlayerSessionStore.DailyDoubleRole { store.dailyDoubleRole }

    /// A Daily Double someone else is answering (or nobody yet): no buzzer for this player.
    private var isLockedByDailyDouble: Bool {
        switch role {
        case .other, .waitingForHost: return true
        case .none, .you: return false
        }
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            let layout = landscape ? AnyLayout(HStackLayout(spacing: 16)) : AnyLayout(VStackLayout(spacing: 16))
            layout {
                ScreenScroll {
                    VStack(spacing: 12) {
                        ClueHeaderView(clue: clue, isDailyDouble: store.activeClueIsDailyDouble)
                        DailyDoubleBanner(role: role)
                        // The banner and the locked panel already say it; repeating it only pushes the clue up.
                        if !isLockedByDailyDouble { statusLine }
                    }
                }
                .frame(maxHeight: landscape ? .infinity : max(geo.size.height * 0.42, 170))
                .frame(maxWidth: landscape ? geo.size.width * 0.5 : .infinity)

                if isLockedByDailyDouble {
                    DailyDoubleLockedPanel(role: role)
                } else {
                    BuzzerButton(state: state, showsTooEarly: showsTooEarly, onPress: press)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
        .onAppear { Haptics.prepare() }
        .onChange(of: state) { old, new in stateChanged(from: old, to: new) }
    }

    /// A line under the clue that restates the buzzer in words (Nielsen #1: visibility of status).
    private var statusLine: some View {
        Text(statusText)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    private var statusText: String {
        switch role {
        case .you: return "The Host chose you. Say your answer out loud."
        case .other, .waitingForHost, .none: break
        }
        switch state {
        case .disabled: return "The Host is reading the clue. Buzzers will open in a moment."
        case .open: return "Buzzers are open. First to press gets to answer."
        case .active: return "You buzzed first. Say your answer out loud."
        case .queued(let position): return position == 1
            ? "Someone else is answering. You're next if they miss."
            : "Someone else is answering. \(position - 1) other player(s) are ahead of you."
        case .lockedOut: return "You missed this clue, so you can't buzz again."
        }
    }

    private func press() {
        switch store.buzz() {
        case .sent:
            Haptics.buzzSent()
        case .tooEarly, .cooldown:
            Haptics.tooEarly()
            tooEarlyTask?.cancel()
            showsTooEarly = true
            tooEarlyTask = Task {
                try? await Task.sleep(for: PlayerSessionStore.earlyTapCooldown)
                if !Task.isCancelled { showsTooEarly = false }
            }
        case .ignored:
            break
        }
    }

    private func stateChanged(from old: PlayerBuzzerState, to new: PlayerBuzzerState) {
        switch new {
        case .active:
            Haptics.youreUp()
            if case .you(let wager) = role {
                announce("You're up for the Daily Double! Your wager is \(wager) dollars. Say your answer.")
            } else {
                announce("You're up! Say your answer.")
            }
        case .open:
            if old == .disabled { Haptics.ready(); announce("Buzzers open.") }
        case .lockedOut:
            Haptics.lockedOut()
            announce("Locked out.")
        case .queued(let position):
            announce("Number \(position) in line.")
        case .disabled:
            break
        }
    }

    private func announce(_ text: String) {
        AccessibilityNotification.Announcement(text).post()
    }
}
