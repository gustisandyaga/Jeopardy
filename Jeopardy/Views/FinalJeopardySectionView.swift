//
//  FinalJeopardySectionView.swift
//  Jeopardy
//
//  Optional bonus round shown below BoardGridView. If the Host hasn't set
//  one up, this is just a slim "Add Final Jeopardy Clue" row. Once a clue
//  exists it shows a compact, clickable summary row.
//

import SwiftUI
import SwiftData

struct FinalJeopardySectionView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(GameSession.self) private var session
    @Environment(MultiplayerHostCoordinator.self) private var host
    @Query(filter: #Predicate<Clue> { clue in clue.isFinalJeopardy == true })
    private var finalJeopardyClues: [Clue]

    @AppStorage(BoardTheme.storageKey) private var boardThemeRaw: String = BoardTheme.parchment.rawValue

    @State private var isConfirmingRemove = false

    private var theme: BoardTheme {
        BoardTheme(rawValue: boardThemeRaw) ?? .parchment
    }

    private var finalClue: Clue? { finalJeopardyClues.first }

    var body: some View {
        // No Divider and no outer top padding: the board's backdrop ends
        // exactly where this footer's region begins, and that color change IS
        // the separator (Gestalt common region). The old Divider plus
        // `.padding(.vertical, 8)` left an 8pt strip of bare window color
        // above a stray line.
        //
        // Fill and text come from the BoardTheme, so under Broadcast the
        // footer is dark with the board (it used to stay a light system strip
        // below a dark board). Parchment still follows the system appearance.
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "star.fill").foregroundColor(.jeopardyGold)
                    .accessibilityHidden(true)
                Text("FINAL JEOPARDY").font(.system(size: 14, weight: .heavy))
                    .foregroundColor(theme.barText)
                Spacer()

                if finalClue == nil {
                    NavigationLink {
                        AddClueScreen(isFinalJeopardy: true)
                    } label: {
                        Label("Add Final Jeopardy Clue", systemImage: "plus.circle")
                            .foregroundColor(theme.barText)
                    }
                    .buttonStyle(.plain)
                } else {
                    Button(role: .destructive) {
                        isConfirmingRemove = true
                    } label: {
                        Label("Remove", systemImage: "trash")
                            .foregroundColor(theme.barText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove Final Jeopardy clue")
                }
            }
            .padding(.horizontal)

            // The stage control ("Open Final Clue & Answering") lives on the
            // clue screen: this footer is hidden once the Final clue is open.
            if host.isHosting {
                Text("Hosting · PIN \(host.roomPIN) · \(host.connectedPlayerIDs.count) connected")
                    .font(.caption)
                    .foregroundColor(theme.barSecondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal)
            }

            if let finalClue {
                NavigationLink(destination: ClueDetailView(clue: finalClue)) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Final Jeopardy Ready!")
                                .font(.subheadline)
                                .lineLimit(2)
                                .foregroundColor(theme.barText)
                            Text(session.isOpened(finalClue.id) ? "Opened" : "Not opened yet — tap to open or edit")
                                .font(.caption2)
                                .foregroundColor(theme.barSecondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right.circle.fill")
                            .foregroundColor(.jeopardyInfo)
                            .accessibilityHidden(true)
                    }
                    .padding()
                    .background(Color.jeopardyInfo.opacity(0.08))
                    .cornerRadius(10)
                }
                .buttonStyle(.plain)
                .padding(.horizontal)
                .simultaneousGesture(TapGesture().onEnded {
                    session.selectClue(finalClue)
                })
            } else {
                Text("Optional — add a Final Jeopardy clue to play a bonus round after the board is cleared.")
                    .font(.caption)
                    .foregroundColor(theme.barSecondaryText)
                    .padding(.horizontal)
                    .padding(.bottom)
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background(theme.barFill)
        .barColorScheme(of: theme)
        // (Nielsen #5) Removing also deletes the clue's attached media.
        .confirmationDialog(
            "Remove the Final Jeopardy clue?",
            isPresented: $isConfirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Remove Clue", role: .destructive) { deleteFinalClue() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This also deletes its attached media and can't be undone.")
        }
    }

    private func deleteFinalClue() {
        guard let finalClue else { return }
        MediaStore.deleteVideo(filename: finalClue.videoFileName)
        modelContext.delete(finalClue)
        try? modelContext.save()
    }
}
