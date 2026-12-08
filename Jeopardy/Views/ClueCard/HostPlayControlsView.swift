//
//  HostPlayControlsView.swift
//  Jeopardy
//
//  The Host's controls for phones, shown on the clue screen right above
//  Reveal Answer. What it shows depends on how the clue is played:
//
//   - Buzzer clue:        open/close buzzers, who is on the floor, who is next,
//                         Wrong / Next (deducts the clue value), Reset Buzzers.
//   - Daily Double:       a setup strip first (player + wager, `DailyDoubleSetupView`); the
//                         assigned player holds the floor, so there is no Open Buzzers.
//   - Multiple choice:    "X / Y Locked In" while hidden; each player's pick
//                         once the answer is revealed.
//   - Final Jeopardy:     wagers-in / answers-in count and the button that moves
//                         phones from wagering to answering.
//
//  Design notes
//   - Visibility of system status (Nielsen #1): the live state is text with a
//     symbol, and a new buzz is announced to VoiceOver (it would otherwise be a
//     silent visual change).
//   - Recognition over recall (#6): every control is a visible button; ⌘B is a
//     shortcut for the most frequent one, not the only way.
//   - Gestalt common region: the whole block sits in one tinted rounded region,
//     apart from the clue itself.
//   - Not colour alone (WCAG 1.4.1): right/wrong picks pair a symbol and a word
//     with the colour.
//   - Colours come from the BoardTheme (card fill/edge, text) and the adaptive
//     tokens, so the card matches the clue screen under Parchment and Broadcast.
//

import SwiftUI
import JeopardyKit

struct HostPlayControlsView: View {
    let clue: Clue

    @Environment(GameSession.self) private var session
    @Environment(MultiplayerHostCoordinator.self) private var host
    @AppStorage(BoardTheme.storageKey) private var boardThemeRaw: String = BoardTheme.parchment.rawValue
    private var theme: BoardTheme { BoardTheme(rawValue: boardThemeRaw) ?? .parchment }

    /// Wide enough for the three buzzer buttons on one row, narrow enough
    /// that the card doesn't stretch across a wide window with empty space.
    static let maxWidth: CGFloat = 600

    private var connectedPlayers: [PlayerState] {
        session.players.filter { host.isPlayerConnected($0.id) }
    }

    private func name(of id: UUID) -> String {
        session.player(id)?.name ?? "Player"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if clue.isDailyDouble && !clue.isFinalJeopardy {
                DailyDoubleSetupView(clue: clue, theme: theme)
                Divider()
            }
            switch session.interactionMode(for: clue) {
            case .buzzer:
                if !session.isAnswerRevealed { BuzzerControls(theme: theme, name: name(of:), isDailyDouble: clue.isDailyDouble) }
            case .multipleChoice:
                MultipleChoiceStatus(clue: clue, theme: theme, connectedPlayers: connectedPlayers)
            case .finalJeopardyWager, .finalJeopardyAnswer:
                FinalStageControls(theme: theme, connectedPlayers: connectedPlayers)
            }
        }
        .foregroundStyle(theme.barText)
        // Centered by the parent VStack; content inside reads from the left.
        .frame(maxWidth: Self.maxWidth, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.controlPanelFill))
        .overlay {
            if let edge = theme.controlPanelEdge {
                RoundedRectangle(cornerRadius: 12).strokeBorder(edge, lineWidth: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Phone controls")
    }
}

// MARK: - Buzzer

private struct BuzzerControls: View {
    let theme: BoardTheme
    let name: (UUID) -> String
    let isDailyDouble: Bool
    @Environment(GameSession.self) private var session

    private var onFloor: UUID? { session.buzzedPlayerID }

    private var statusText: String {
        if isDailyDouble {
            // The Host decides who answers; nobody races for it.
            if let onFloor { return "\(name(onFloor)) is answering for $\(session.effectiveClueValue)" }
            return session.dailyDoublePlayerID == nil ? "Assign a player above to start" : "Daily Double answered"
        }
        if let onFloor {
            let waiting = session.buzzQueue.count
            return "\(name(onFloor)) buzzed in" + (waiting > 0 ? " · \(waiting) waiting" : "")
        }
        return session.buzzersOpen ? "Buzzers open, waiting for a buzz" : "Buzzers closed"
    }

    private var statusSymbol: String {
        if onFloor != nil { return "hand.raised.fill" }
        if isDailyDouble { return "person.crop.circle.badge.questionmark" }
        return session.buzzersOpen ? "bell.fill" : "bell.slash"
    }

    /// Nothing to reset: buzzers closed, nobody on the floor, no line, no lock-outs.
    private var hasNothingToReset: Bool {
        if isDailyDouble { return session.lockedOutPlayerIDs.isEmpty && session.wrongPenalties.isEmpty }
        return !session.buzzersOpen && session.buzzedPlayerID == nil
            && session.buzzQueue.isEmpty && session.lockedOutPlayerIDs.isEmpty
    }

    @ViewBuilder
    private var buttons: some View {
        if isDailyDouble {
            EmptyView()   // no Open/Close: the assigned player already has the floor
        } else if session.buzzersOpen {
            Button {
                session.closeBuzzers()
            } label: {
                Label("Close Buzzers", systemImage: "bell.slash")
            }
            .help("Stop new buzzes. Anyone already buzzed in keeps their place.")
        } else {
            Button {
                session.openBuzzers()
            } label: {
                Label("Open Buzzers", systemImage: "bell.fill")
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("b", modifiers: .command)
            .help("Let phones buzz in (⌘B). Do this when you have finished reading the clue.")
        }

        Button {
            session.markBuzzedAnswerWrong()
        } label: {
            Label("Wrong / Next", systemImage: "xmark.circle")
        }
        .disabled(onFloor == nil)
        .help("Mark the answer wrong: take $\(session.effectiveClueValue) off the player on the floor, lock them out of this clue and give the floor to the next in line.")

        Button {
            session.resetBuzzers()
        } label: {
            Label("Reset Buzzers", systemImage: "arrow.counterclockwise")
        }
        .disabled(hasNothingToReset)
        .help(hasNothingToReset
              ? "Nothing to reset: the buzzers are closed and nobody has buzzed."
              : "Clear who buzzed, the line and every lock-out for this clue, and close the buzzers.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label {
                Text(statusText).font(.headline)
            } icon: {
                Image(systemName: statusSymbol)
                    .foregroundStyle(onFloor != nil ? Color.jeopardyGold : theme.barSecondaryText)
            }
            // One element, so VoiceOver reads the whole status as one thing.
            .accessibilityElement(children: .combine)

            if !session.buzzQueue.isEmpty {
                // Primary, not secondary: this is information the Host acts on,
                // and secondary text on the tinted panel is only 4.0:1.
                Text("Next: " + session.buzzQueue.map(name).joined(separator: ", "))
                    .font(.callout)
            }
            if !session.lockedOutPlayerIDs.isEmpty {
                Text("Locked out: " + session.lockedOutPlayerIDs.map(name).sorted().joined(separator: ", "))
                    .font(.callout)
            }

            // One row when it fits, stacked when the window is narrow.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(alignment: .leading, spacing: 8) { buttons }
            }
            .controlSize(.regular)
        }
        // A buzz is a silent visual change for a VoiceOver user: say it.
        .onChange(of: session.buzzedPlayerID) { _, new in
            if let new { AccessibilityNotification.Announcement("\(name(new)) buzzed in").post() }
        }
    }
}

// MARK: - Multiple choice

private struct MultipleChoiceStatus: View {
    let clue: Clue
    let theme: BoardTheme
    let connectedPlayers: [PlayerState]
    @Environment(GameSession.self) private var session
    @Environment(MultiplayerHostCoordinator.self) private var host

    private var lockedIn: Int {
        connectedPlayers.filter { session.submittedChoicesByPlayer[$0.id] != nil }.count
    }

    var body: some View {
        if session.isAnswerRevealed {
            VStack(alignment: .leading, spacing: 6) {
                Text("Phone answers").font(.headline)
                if connectedPlayers.isEmpty && session.submittedChoicesByPlayer.isEmpty {
                    Text("No phones were connected.").font(.callout)
                }
                ForEach(session.players.filter { session.submittedChoicesByPlayer[$0.id] != nil || host.isPlayerConnected($0.id) }) { player in
                    pickRow(for: player)
                }
            }
        } else {
            LockedInBadge(theme: theme, text: "\(lockedIn) / \(connectedPlayers.count) Locked In",
                          detail: "Players who have picked an option on their phone. What they picked stays hidden until you reveal.")
        }
    }

    private func pickRow(for player: PlayerState) -> some View {
        let pick = session.submittedChoicesByPlayer[player.id]
        let isRight = pick == clue.correctChoiceIndex
        return HStack(spacing: 8) {
            Text(player.name).lineLimit(1)
            Spacer()
            if let pick {
                // Symbol + word + colour: the result never rides on colour alone.
                // Only the symbol is coloured; the words stay primary because
                // red text on the dark tinted panel is below the 4.5:1 target.
                Label {
                    Text(isRight ? "\(choiceLetter(for: pick)) · Correct" : "\(choiceLetter(for: pick)) · Incorrect")
                        .fontWeight(.semibold)
                } icon: {
                    Image(systemName: isRight ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(isRight ? Color.jeopardyCorrect : Color.jeopardyIncorrect)
                }
            } else {
                Text("No answer")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Final Jeopardy

private struct FinalStageControls: View {
    let theme: BoardTheme
    let connectedPlayers: [PlayerState]
    @Environment(GameSession.self) private var session

    private var isAnswering: Bool { session.finalJeopardyStage == .answering }

    private var inCount: Int {
        connectedPlayers.filter { player in
            isAnswering
                ? (player.finalTextAnswer != nil || player.finalSelectedChoiceIndex != nil)
                : player.finalWager != nil
        }.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                LockedInBadge(theme: theme, text: "\(inCount) / \(connectedPlayers.count) \(isAnswering ? "Answers" : "Wagers") In",
                              detail: isAnswering
                                ? "Phones that have sent a Final Jeopardy answer."
                                : "Phones that have locked in a Final Jeopardy wager.")
                Spacer()
            }
            if isAnswering {
                Label {
                    Text("Final clue is open on phones").font(.callout.weight(.semibold))
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.jeopardyCorrect)
                }
            } else {
                Button {
                    session.beginFinalJeopardyAnswering()
                } label: {
                    Label("Open Final Clue & Answering", systemImage: "lock.open.fill")
                }
                .buttonStyle(.borderedProminent)
                .help("Show the clue on phones and start taking answers. Do this once wagers are in: phones can't wager after this.")
                Text("Phones show only the category until you do.")
                    .font(.caption).foregroundStyle(theme.barSecondaryText)
            }
        }
    }
}

// MARK: - Shared badge

/// "X / Y …" counter. A capsule with the words in it, so the number is never
/// just a colour or an icon.
private struct LockedInBadge: View {
    let theme: BoardTheme
    let text: String
    let detail: String

    var body: some View {
        Label(text, systemImage: "lock.fill")
            .font(.headline.monospacedDigit())
            .foregroundStyle(theme.barText)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(Color.jeopardyInfo.opacity(0.14)))
            .overlay(Capsule().strokeBorder(Color.jeopardyInfo, lineWidth: 1))
            .help(detail)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
            .accessibilityHint(detail)
    }
}
