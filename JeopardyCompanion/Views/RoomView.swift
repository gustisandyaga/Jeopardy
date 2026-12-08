//
//  RoomView.swift
//  JeopardyCompanion
//
//  Everything inside a room: a persistent header (where you are, link health,
//  Leave) over the screen that matches what the Host is doing. Choosing the
//  screen is a pure function of the snapshot (see `screen`), so a phone that
//  reconnects lands on the right one with no extra state.
//
//  Nielsen #1: link health is always visible, in words and an icon.
//  Nielsen #3/#5: Leave asks first, and says your seat is kept.
//

import SwiftUI
import JeopardyKit

struct RoomView: View {
    let store: PlayerSessionStore
    @State private var confirmsLeave = false

    var body: some View {
        VStack(spacing: 0) {
            header
            if !store.isLive { linkBanner }
            screen
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) { noticeToast }
        .confirmationDialog("Leave this game?", isPresented: $confirmsLeave, titleVisibility: .visible) {
            Button("Leave game", role: .destructive) { store.leave() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text("Your seat and score are kept, so you can rejoin this game.")
        }
    }

    // MARK: - Screen choice

    @ViewBuilder
    private var screen: some View {
        if let snapshot = store.snapshot {
            if snapshot.phase == .finished {
                SummaryView(store: store)
            } else if let clue = snapshot.activeClue {
                if let request = store.wagerRequest {
                    WagerView(store: store, request: request, clue: clue)
                } else if let revealed = snapshot.revealedAnswer {
                    RevealView(store: store, clue: clue, revealed: revealed)
                } else {
                    switch clue.interactionMode {
                    case .buzzer: BuzzerView(store: store, clue: clue)
                    case .multipleChoice: ChoiceView(store: store, clue: clue)
                    case .finalJeopardyWager: waiting("Wagers are closed. Waiting for the Host to open the Final Jeopardy clue.")
                    case .finalJeopardyAnswer: FinalAnswerView(store: store, clue: clue)
                    }
                }
            } else {
                ScoreboardView(store: store)
            }
        } else {
            VStack(spacing: 12) {
                ProgressView()
                Text("Joining…").font(.headline)
            }
        }
    }

    private func waiting(_ text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: "hourglass").font(.largeTitle).accessibilityHidden(true)
            Text(text).font(.headline).multilineTextAlignment(.center)
        }
        .padding(24)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if store.isPractice {
                        Text("PRACTICE")
                            .font(.caption.weight(.heavy))
                            .lineLimit(1).fixedSize()
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(Color.companionSaffron, in: Capsule())
                            .foregroundStyle(Color.companionNavy)
                    } else {
                        Text(store.hostName).font(.subheadline.weight(.bold)).lineLimit(1)
                    }
                }
                // Link health stays in view in words + icon, never colour alone (Nielsen #1).
                HStack(spacing: 4) {
                    Image(systemName: store.isLive ? "wifi" : "wifi.exclamationmark").accessibilityHidden(true)
                    Text(statusLine)
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if let practice = store.practice { practiceMenu(practice) }
            Button { confirmsLeave = true } label: {
                Label("Leave", systemImage: "rectangle.portrait.and.arrow.right")
                    .labelStyle(.iconOnly)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("Leave game")
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .accessibilityElement(children: .contain)
    }

    private var statusLine: String {
        let room = store.snapshot.map { "Room \($0.roomCode)" } ?? "Joining"
        return store.isLive ? "\(room) · Connected" : "\(room) · Offline"
    }

    /// Practice mode stands in for the Host's actions. Visible as a labelled
    /// button, not buried (Nielsen #6: recognition over recall).
    private func practiceMenu(_ practice: PracticeHost) -> some View {
        Menu {
            ForEach(PracticeHost.Scenario.menu) { scenario in
                Button {
                    practice.apply(scenario)
                } label: {
                    Label(scenario.title, systemImage: scenario.symbol)
                }
            }
        } label: {
            Label("Scenes", systemImage: "list.bullet.rectangle")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 12).frame(minHeight: 44)
                .background(Color(.secondarySystemBackground), in: Capsule())
        }
        .accessibilityLabel("Practice scenarios")
    }

    private var linkBanner: some View {
        HStack(spacing: 10) {
            ProgressView()
            Text(bannerText).font(.subheadline.weight(.semibold))
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.companionAmberText.opacity(0.15))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.companionAmberText).frame(height: 2) }
        .accessibilityElement(children: .combine)
    }

    private var bannerText: String {
        switch store.connectionState {
        case .reconnecting(let attempt): return "Connection lost. Reconnecting (try \(attempt))… Your seat is saved."
        default: return "Connecting…"
        }
    }

    // MARK: - Toast

    @ViewBuilder
    private var noticeToast: some View {
        if let notice = store.notice {
            Button { store.dismissNotice() } label: {
                Label(notice.text, systemImage: "info.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.leading)
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.companionNavy, in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal, 16).padding(.bottom, 8)
            }
            .buttonStyle(.plain)
            .transition(.opacity)
            .accessibilityHint("Double tap to dismiss")
            .onAppear { AccessibilityNotification.Announcement(notice.text).post() }
        }
    }
}
