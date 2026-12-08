import SwiftUI
import SwiftData

struct ContentView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: GameSession
    /// The multiplayer room. Created with the session (it drives that session)
    /// but idle until the Host switches hosting on.
    @State private var host: MultiplayerHostCoordinator
    /// onAppear can fire again (window reopened); restoring twice would roll
    /// live state back to an older snapshot.
    @State private var didRestoreSession = false
    @State private var isShowingAddClue = false // Control the pop-up
    @State private var isConfirmingLoad = false
    @State private var isConfirmingReset = false
    @State private var isConfirmingReactivateAll = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Board content, observed only so the session can drop match state for
    /// clues that were deleted (and keep its content references current).
    @Query private var allClues: [Clue]
    @Query(sort: \Category.displayOrder) private var categories: [Category]

    @AppStorage(BoardTheme.storageKey) private var boardThemeRaw: String = BoardTheme.parchment.rawValue
    private var boardTheme: BoardTheme {
        BoardTheme(rawValue: boardThemeRaw) ?? .parchment
    }

    @AppStorage(BoardGridDensity.storageKey) private var gridDensityRaw: String = BoardGridDensity.comfortable.rawValue
    private var gridDensity: BoardGridDensity {
        BoardGridDensity(rawValue: gridDensityRaw) ?? .comfortable
    }

    init() {
        let session = GameSession(snapshotStore: SessionSnapshotStore())
        _session = State(initialValue: session)
        _host = State(initialValue: MultiplayerHostCoordinator(session: session))
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationStack {
                VStack(spacing: 0) {
                    BoardGridView(
                        onCreateDummyBoard: createDummyBoard,
                        onImportBoard: importBoardAction,
                        onAddClue: { isShowingAddClue = true }
                    )
                    FinalJeopardySectionView()
                }
                .navigationTitle("Jeopardy Board")
                .toolbar {
                    ToolbarItem(placement: .navigation) {
                        HostRoomToolbarButton()
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        // Add Clue Button
                        Button {
                            isShowingAddClue = true
                        } label: {
                            Label("Add Clue", systemImage: "plus.circle.fill")
                        }

                        #if os(macOS)
                        Button {
                            BoardStorage.exportBoard(context: modelContext)
                        } label: {
                            Label("Save Board", systemImage: "square.and.arrow.down")
                        }
                        .help("Save the current board (categories, clues, media) to a file")

                        Button {
                            isConfirmingLoad = true
                        } label: {
                            Label("Load Board", systemImage: "square.and.arrow.up")
                        }
                        .help("Load a board from a file, replacing the current one")
                        #endif

                        // Accessibility options for the Hermann grid illusion some
                        // people see at the board's regular intersections. Two
                        // independent levers, one menu:
                        //  - Layout: Comfortable (moderate gaps, soft edges) vs
                        //    Tight (near-zero gaps — removes the "streets").
                        //  - Theme: Parchment (light) vs Broadcast (dark backdrop,
                        //    ~1.2:1 against the cards instead of 14.7:1).
                        // See BoardGridDensity.swift, BoardTheme.swift, PROJECT.md.
                        Menu {
                            Picker("Board Layout", selection: $gridDensityRaw) {
                                ForEach(BoardGridDensity.allCases) { density in
                                    Label(density.title, systemImage: density.icon)
                                        .tag(density.rawValue)
                                }
                            }
                            .pickerStyle(.inline)

                            Picker("Board Theme", selection: $boardThemeRaw) {
                                ForEach(BoardTheme.allCases) { theme in
                                    Label(theme.title, systemImage: theme.icon)
                                        .tag(theme.rawValue)
                                }
                            }
                            .pickerStyle(.inline)
                        } label: {
                            Label("Board Appearance", systemImage: "paintpalette")
                        }
                        .help("Board Appearance — Layout: \(gridDensity.title) (\(gridDensity.subtitle)). Theme: \(boardTheme.title) (\(boardTheme.subtitle)). Accessibility options for reducing the grid effect some people see on the board.")

                        Button {
                            isConfirmingReactivateAll = true
                        } label: {
                            Label("Reactivate All", systemImage: "arrow.counterclockwise")
                        }
                        .disabled(session.playedClueCount == 0)
                        .help(session.playedClueCount == 0
                              ? "Nothing to reactivate — no clue has been played yet"
                              : "Make every clue playable again, to play this board anew")

                        Button(role: .destructive) {
                            isConfirmingReset = true
                        } label: {
                            Label("Reset Board", systemImage: "trash")
                        }
                        .foregroundColor(.jeopardyIncorrect)
                        .help("Clear the board or replace it with a 5 × 5 sample board")
                    }
                }
                // This triggers the Add Clue pop-up
                .navigationDestination(isPresented: $isShowingAddClue) {
                    AddClueScreen()
                }
                #if os(macOS)
                .confirmationDialog(
                    "Loading a board replaces every category, clue, and Final Jeopardy clue currently on the board. This can't be undone.",
                    isPresented: $isConfirmingLoad,
                    titleVisibility: .visible
                ) {
                    Button("Choose File…", role: .destructive) {
                        BoardStorage.importBoard(context: modelContext, onImported: session.resetForNewBoard)
                    }
                    Button("Cancel", role: .cancel) {}
                }
                #endif
                .confirmationDialog(
                    "Reactivate every clue?",
                    isPresented: $isConfirmingReactivateAll,
                    titleVisibility: .visible
                ) {
                    Button("Reactivate All") { reactivateAllClues() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("\(session.playedClueCount) played clue\(session.playedClueCount == 1 ? "" : "s") will become unplayed, with crossed-out options and 50:50 cleared. Players and scores aren't changed.")
                }
                .confirmationDialog(
                    "Reset Board",
                    isPresented: $isConfirmingReset,
                    titleVisibility: .visible
                ) {
                    Button("Create 5 × 5 Dummy Board") {
                        createDummyBoard()
                    }
                    Button("Clear Board", role: .destructive) {
                        clearBoard()
                    }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("This replaces all current clues and category rules.")
                }
            }

            BottomPlayerBar()
                .background(boardTheme.barFill)
                .shadow(color: .black.opacity(0.1), radius: 5, y: -2)
        }
        // One session for the whole window; every board, clue and player view
        // reads it from the environment (NavigationStack destinations, sheets
        // and popovers inherit it).
        .environment(session)
        .environment(host)
        // Broadcast is a dark set: ask the window for the dark appearance so the
        // title, toolbar icons and system controls are light on the dark board
        // (they were dark-on-navy). nil under Parchment = follow the system.
        .preferredColorScheme(boardTheme.barColorScheme)
        .onAppear(perform: restoreSession)
        // Keep the session's content references current and let it drop state
        // for deleted clues. Fires on add/delete, not on edits.
        .onChange(of: allClues.map(\.id)) { _, _ in syncSessionContent() }
        // Flush the debounced snapshot so the last change can't be lost.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.saveNow() }
        }
    }

    // MARK: - Session lifecycle

    /// Direct fetches, not the @Query results: those may not be populated yet
    /// on the first appearance, and an empty list would look like "every clue
    /// was deleted".
    private func restoreSession() {
        guard !didRestoreSession else { return }
        didRestoreSession = true
        let clues = (try? modelContext.fetch(FetchDescriptor<Clue>())) ?? []
        session.restoreSnapshot(validClueIDs: Set(clues.map(\.id)))
        let cats = (try? modelContext.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.displayOrder)]))) ?? []
        session.loadContent(categories: cats, finalJeopardyClue: clues.first { $0.isFinalJeopardy })
        // Videos no clue references (a crash, a discarded edit, an old board). Once per launch, before
        // any editor can be open; it fetches clues itself and deletes nothing if that fetch fails.
        BoardStorage.pruneOrphanedVideos(in: modelContext)
    }

    private func syncSessionContent() {
        session.loadContent(categories: categories, finalJeopardyClue: allClues.first { $0.isFinalJeopardy })
    }

    /// nil on non-macOS platforms — mirrors the toolbar's existing
    /// `#if os(macOS)` guard around Load Board, so the empty-state tile
    /// simply doesn't render there instead of calling into an
    /// unavailable NSOpenPanel-based flow.
    private var importBoardAction: (() -> Void)? {
        #if os(macOS)
        return { BoardStorage.importBoard(context: modelContext, onImported: session.resetForNewBoard) }
        #else
        return nil
        #endif
    }

    /// Resets playthrough state on every clue (Final Jeopardy included) so a
    /// finished or imported board can be played again. Content is untouched;
    /// players/scores are separate (see BottomPlayerBar's reset).
    private func reactivateAllClues() {
        withMotionPreference(reduceMotion: reduceMotion) {
            session.reactivateAll()
        }
    }

    private func clearBoard() {
        withMotionPreference(reduceMotion: reduceMotion) {
            do {
                try BoardStorage.deleteWholeBoard(in: modelContext)
                session.resetForNewBoard()
            } catch {
                print("Failed to reset board: \(error.localizedDescription)")
            }
        }
    }

    private func createDummyBoard() {
        clearBoard()

        let titles = ["History", "Science", "Movies", "Music", "Geography"]
        let pointValues = [200, 400, 600, 800, 1000]
        withMotionPreference(reduceMotion: reduceMotion) {
            for (order, title) in titles.enumerated() {
                let category = Category(title: title, displayOrder: order)
                modelContext.insert(category)
                for (clueIndex, points) in pointValues.enumerated() {
                    modelContext.insert(Clue(
                        category: category,
                        question: "Sample question \(clueIndex + 1) for \(title)",
                        answer: "Sample answer \(clueIndex + 1)",
                        points: points
                    ))
                }
            }
            try? modelContext.save()
        }
    }
}
