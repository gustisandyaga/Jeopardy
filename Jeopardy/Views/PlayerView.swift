import SwiftUI
import JeopardyKit

struct PlayerView: View {
    @Environment(GameSession.self) private var session
    @AppStorage(BoardTheme.storageKey) private var boardThemeRaw: String = BoardTheme.parchment.rawValue

    /// A snapshot of this player; all changes go through `session` intents.
    let player: PlayerState
    let currentCluePoints: Int
    let isFinalJeopardyActive: Bool
    /// The clue currently open in ClueDetailView, if any. Passed through so
    /// GimmickBar can target 50:50 at a live multiple-choice clue.
    let activeClue: Clue?

    @State private var isAdjustingScore = false
    @State private var isConfirmingReset = false
    @State private var isConfirmingRemove = false

    // Consider this to be in ContentView
    @FocusState private var nameFocus: Bool

    private var theme: BoardTheme {
        BoardTheme(rawValue: boardThemeRaw) ?? .parchment
    }

    private var nameBinding: Binding<String> {
        Binding(get: { player.name }, set: { session.renamePlayer(player.id, to: $0) })
    }

    private var wagerBinding: Binding<Int?> {
        Binding(get: { player.finalWager }, set: { session.submitFinalWager(playerID: player.id, wager: $0) })
    }

    /// This player picks the next clue (the last one to answer correctly, or the Host's override).
    private var hasBoardControl: Bool { session.boardControllerPlayerID == player.id }

    var body: some View {
        VStack(spacing: 12) {
            // Always reserve the row so every card keeps the same height whether or not
            // anyone has control (no layout jump when the first correct answer lands).
            boardControlRow

            TextField("Name", text: nameBinding)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .accessibilityLabel("Player name")
                .focused(self.$nameFocus, equals: true)

            // We hide this for now
            // CONSIDER BRINGING IT BACK WHEN FUNCTION IS IMPLEMENTED
            // GimmickBar(player: player, activeClue: activeClue)

            Text("\(player.score)")
                .font(.system(size: 28, weight: .bold, design: .monospaced))
                .foregroundColor(theme.barText)
                .accessibilityLabel("\(player.name) score")
                .accessibilityValue("\(player.score) dollars")

            if isFinalJeopardyActive {
                finalJeopardyControls
            } else {
                HStack {
                    Button("-") { session.adjustScore(playerID: player.id, by: -currentCluePoints) }
                        .accessibilityLabel("Subtract \(currentCluePoints) dollars from \(player.name)")
                    Button("+") { session.adjustScore(playerID: player.id, by: currentCluePoints) }
                        .accessibilityLabel("Add \(currentCluePoints) dollars to \(player.name)")
                }
                .buttonStyle(.bordered)
            }
        }
        .padding()
        .frame(width: 180, height: isFinalJeopardyActive ? 212 : 172)
        .background(theme.playerCardFill)
        .cornerRadius(10)
        // Broadcast: a thin outline carries the card's edge against the dark
        // bar (WCAG 1.4.11); Parchment keeps its shadow-only separation.
        .overlay {
            if let edge = theme.playerCardEdge {
                RoundedRectangle(cornerRadius: 10).strokeBorder(edge, lineWidth: 1)
            }
        }
        // Board control: a thick accent outline (Gestalt figure/ground: the one card that
        // differs in more than text) on top of the "Your Pick" badge. Not colour alone.
        .overlay {
            if hasBoardControl {
                RoundedRectangle(cornerRadius: 10).strokeBorder(theme.boardControlAccent, lineWidth: 3)
            }
        }
        .shadow(radius: 2)
        .barColorScheme(of: theme)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(hasBoardControl ? "\(player.name), picks the next clue" : player.name)
        .contextMenu {
                // The automatic choice (last correct buzzer answer) can be wrong: let the Host fix it.
                if hasBoardControl {
                    Button {
                        session.setBoardController(nil)
                    } label: {
                        Label("Clear Board Control", systemImage: "star.slash")
                    }
                } else {
                    Button {
                        session.setBoardController(player.id)
                    } label: {
                        Label("Give Board Control", systemImage: "star")
                    }
                }

                Button {
                    isAdjustingScore = true
                } label: {
                    Label("Adjust Score (Wager)…", systemImage: "dollarsign.circle")
                }

                Button(role: .destructive) {
                    isConfirmingReset = true
                } label: {
                    Label("Reset Score to 0", systemImage: "arrow.counterclockwise")
                }

                if player.hasUsedAnyGimmick {
                    Button {
                        session.resetGimmicks(playerID: player.id)
                    } label: {
                        Label("Reset Power-ups", systemImage: "sparkles")
                    }
                }

                Divider()

                Button(role: .destructive) {
                    isConfirmingRemove = true
                } label: {
                    Label("Remove Player", systemImage: "trash")
                }
            }
        .confirmationDialog(
            "Reset \(player.name)'s score to $0?",
            isPresented: $isConfirmingReset,
            titleVisibility: .visible
        ) {
            Button("Reset Score", role: .destructive) { session.resetScore(playerID: player.id) }
            Button("Cancel", role: .cancel) {}
        }
        // (Nielsen #5) Removing a player also discards their score and
        // used power-ups, so confirm first.
        .confirmationDialog(
            "Remove \(player.name) from the game?",
            isPresented: $isConfirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Remove Player", role: .destructive) { session.removePlayer(player.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Their score and wager are lost and can't be recovered.")
        }
        .sheet(isPresented: $isAdjustingScore) {
            ScoreAdjustmentView(player: player, suggestedWager: currentCluePoints)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            nameFocus = false
        }
    }

    @ViewBuilder
    private var boardControlRow: some View {
        if hasBoardControl {
            Label("Your Pick", systemImage: "star.fill")
                .font(.caption.weight(.bold))
                .foregroundColor(theme.barText)
                .padding(.horizontal, 8)
                .padding(.vertical, 2)
                .overlay(Capsule().strokeBorder(theme.boardControlAccent, lineWidth: 1.5))
                // The star is decoration for the word; VoiceOver reads the card label above.
                .accessibilityHidden(true)
        } else {
            Color.clear.frame(height: 20).accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private var finalJeopardyControls: some View {
        if player.finalResult == nil {
            TextField("Wager", value: wagerBinding, format: .number)
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.center)
                .help("This player's Final Jeopardy wager")
                .accessibilityLabel("\(player.name) Final Jeopardy wager")

            HStack(spacing: 8) {
                Button("Incorrect") { session.resolveFinalJeopardy(playerID: player.id, as: .incorrect) }
                    .foregroundColor(.jeopardyIncorrect)
                Button("Correct") { session.resolveFinalJeopardy(playerID: player.id, as: .correct) }
            }
            .buttonStyle(.bordered)
            .disabled((player.finalWager ?? 0) <= 0)
        } else {
            Text("Wager: $\(player.finalWager ?? 0) — \(resultLabel)")
                .font(.caption)
                .foregroundColor(player.finalResult == .correct ? .jeopardyCorrect : .jeopardyIncorrect)
            Button("Undo Result") { session.undoFinalResult(playerID: player.id) }
                .buttonStyle(.bordered)
        }
    }

    private var resultLabel: String {
        player.finalResult == .correct ? "Correct" : "Incorrect"
    }
}

// MARK: - Manual / wager-style score adjustment

/// Lets the Host apply a custom point change to one player's score — the
/// mechanism used for Daily Double and Final Jeopardy wagers (where the
/// amount at stake isn't one of the fixed board values) as well as any
/// other manual correction. "Correct" adds the amount, "Incorrect"
/// subtracts it, and "Set Score To…" overwrites it directly.
struct ScoreAdjustmentView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(GameSession.self) private var session
    let player: PlayerState
    var suggestedWager: Int = 0

    @State private var amountText: String = ""

    private var amount: Int {
        Int(amountText.trimmingCharacters(in: .whitespaces)) ?? 0
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack {
                        Text("Player")
                        Spacer()
                        Text(player.name).foregroundColor(.secondary)
                    }
                    HStack {
                        Text("Current Score")
                        Spacer()
                        Text("$\(player.score)").foregroundColor(.secondary)
                    }
                }

                Section("Wager / Adjustment Amount") {
                    TextField("Amount", text: $amountText)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                    if suggestedWager > 0 {
                        Button("Use Clue Value ($\(suggestedWager))") {
                            amountText = String(suggestedWager)
                        }
                    }
                }

                Section("Apply") {
                    Button {
                        session.adjustScore(playerID: player.id, by: amount)
                        dismiss()
                    } label: {
                        Label("Mark Correct (+$\(max(amount, 0)))", systemImage: "checkmark.circle.fill")
                    }
                    .disabled(amount <= 0)

                    Button {
                        session.adjustScore(playerID: player.id, by: -amount)
                        dismiss()
                    } label: {
                        Label("Mark Incorrect (-$\(max(amount, 0)))", systemImage: "xmark.circle.fill")
                    }
                    .disabled(amount <= 0)
                    .foregroundColor(.jeopardyIncorrect)

                    Button {
                        session.setScore(playerID: player.id, to: amount)
                        dismiss()
                    } label: {
                        Label("Set Score To $\(amount)", systemImage: "equal.circle")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Adjust Score")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .frame(minWidth: 360, minHeight: 380)
            .onAppear {
                if suggestedWager > 0 {
                    amountText = String(suggestedWager)
                }
            }
        }
    }
}

struct BottomPlayerBar: View {
    @Environment(GameSession.self) private var session
    @AppStorage(BoardTheme.storageKey) private var boardThemeRaw: String = BoardTheme.parchment.rawValue

    @State private var isConfirmingResetAll = false
    @State private var isConfirmingResetFinalWagers = false

    private var theme: BoardTheme {
        BoardTheme(rawValue: boardThemeRaw) ?? .parchment
    }

    private var players: [PlayerState] { session.players }
    private var activeClue: Clue? { session.activeClue }
    /// Value of the clue on screen; 0 when none (and for Final Jeopardy).
    /// What the manual +/- buttons move: the Daily Double wager when one is set, else the clue value.
    private var activeCluePoints: Int { session.dailyDoubleWager ?? activeClue?.points ?? 0 }
    private var isFinalJeopardyActive: Bool { activeClue?.isFinalJeopardy == true }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Title and Add Button
            HStack {
                Spacer()
                Text("Players")
                    .font(.headline)
                    .foregroundColor(theme.barText)
                
                Button { session.addPlayer() } label: {
                    Image(systemName: "person.badge.plus")
                        .foregroundColor(theme.barText)
                }
                .buttonStyle(.plain)
                .help("Add Player")
                .accessibilityLabel("Add player")

                if !players.isEmpty {
                    Button {
                        isConfirmingResetAll = true
                    } label: {
                        Image(systemName: "arrow.counterclockwise.circle")
                            .foregroundColor(theme.barText)
                    }
                    .buttonStyle(.plain)
                    .help("Reset All Scores to $0 and clear used power-ups")
                    .accessibilityLabel("Reset all scores")
                }
                if isFinalJeopardyActive, !players.isEmpty {
                    Button {
                        isConfirmingResetFinalWagers = true
                    } label: {
                        Label("Reset Final Wagers", systemImage: "dollarsign.arrow.circlepath")
                            .foregroundColor(theme.barText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear every Final Jeopardy wager and result without changing scores")
                }
                Spacer()
            }
            .padding(.horizontal)
            .confirmationDialog(
                "Reset every player's score to $0 and clear their used power-ups?",
                isPresented: $isConfirmingResetAll,
                titleVisibility: .visible
            ) {
                Button("Reset All Scores", role: .destructive) { resetAllScores() }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(
                "Clear every Final Jeopardy wager and result? Scores will not change.",
                isPresented: $isConfirmingResetFinalWagers,
                titleVisibility: .visible
            ) {
                Button("Clear Final Wagers", role: .destructive) { resetFinalJeopardyWagers() }
                Button("Cancel", role: .cancel) {}
            }

            // The Centering Area
            GeometryReader { geometry in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 20) {
                        Spacer(minLength: 0)
                        
                        ForEach(players) { player in
                            PlayerView(
                                player: player,
                                currentCluePoints: activeCluePoints,
                                isFinalJeopardyActive: isFinalJeopardyActive,
                                activeClue: activeClue
                            )
                        }
                        
                        Spacer(minLength: 0)
                    }
                    .frame(minWidth: geometry.size.width)
                }
            }
            .frame(height: isFinalJeopardyActive ? 232 : 192)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .barColorScheme(of: theme)
    }

    // MARK: - Logic

    private func resetAllScores() {
        session.resetScores()
    }

    private func resetFinalJeopardyWagers() {
        session.resetWagers()
    }
}
