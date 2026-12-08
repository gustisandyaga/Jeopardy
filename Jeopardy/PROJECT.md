# Jeopardy (macOS Host App) — Project Notes

Read this first if you're picking this project back up (human or Claude).

**Latest change (2026-12-08, later):** the iPhone companion app (step 4), target
`JeopardyCompanion` in the same Xcode project: finds the Mac over Bonjour, joins with the
PIN, and is each player's buzzer / choice picker / wager and Final Jeopardy entry. Has a
Practice / Demo Mode. Built, harness-tested and rendered, **not yet run on a device or in
the simulator UI**. See `Doc/2026-12-08-update.md`, "Later update: iOS companion".

**Before that (2026-12-08):** Host multiplayer (step 3). The Host can switch on a
LAN room (Bonjour `_jeopardy-host._tcp`, WebSocket frames, room code + 4-digit PIN);
`MultiplayerHostCoordinator` routes phone messages into `GameSession` and
rebroadcasts per-player snapshots automatically; toolbar pill + popover, buzzer /
multiple-choice / Final Jeopardy host controls on the clue screen. No phone app
yet. See `Doc/2026-12-08-update.md`.

**Earlier (2026-12-07, later):** multiplayer groundwork. New local Swift
package `Packages/JeopardyKit` (wire protocol, DTOs, transport protocols,
`PlayerState`); `GameSession` can project per-player snapshots and process
player intents. No networking yet. See `Doc/2026-12-07-update.md`, "Later update".

**Earlier the same day:** data-layer refactor. `Category` is a real
SwiftData model; match state moved out of SwiftData into an `@Observable
GameSession` with JSON snapshot persistence; board file format is now version 4.
See `Doc/2026-12-07-update.md`. **An existing pre-refactor store cannot be opened
by this version** — export the board with the old build first (§5).

**Previous major change:** Accessibility pass — contrast tokens, a second board
theme ("Broadcast"), hover/VoiceOver tile actions, Reactivate All, Reduce
Motion, VoiceOver labels, delete confirmations. See CLAUDE.md for the rules
and §2/§4 for where things live.

## 1. Overview

A SwiftUI + SwiftData macOS app that replicates a Jeopardy-style board game,
run by a single "Host" on a Mac. The Host builds/loads a board of categories
and clues, players buzz in verbally/off-app, and the Host manually reveals
answers and adjusts scores.

**Scope boundary:** this repo is the macOS host app, the iOS companion app
(`JeopardyCompanion/`, §2) and `Packages/JeopardyKit`, the contract they share. The
LAN transport (Host and phone side) is built; a WebSocket relay for online play is
**not started** — see §7 Backlog.

Xcode project uses a `PBXFileSystemSynchronizedRootGroup`: any file dropped
into `Jeopardy/Jeopardy/` is auto-picked-up by Xcode. You never need to
hand-edit `project.pbxproj` to add a new Swift file.

## 2. Architecture map

```
Packages/JeopardyKit/        — pure Swift, Foundation only, macOS 14 / iOS 17,
                                Swift 6. `swift test --package-path Packages/JeopardyKit`
  Sources/JeopardyKit/
    Models/                   — PlayerState, FinalResult, GimmickType (moved here
                                from the app), BoardDTO (tiles, categories,
                                CluePromptDTO, RevealedAnswerDTO), GameSnapshot
                                (GamePhase, PlayerBuzzerState)
    Protocol/                 — WireEnvelope + WireCodec, ClientMessage,
                                ServerMessage (flat JSON with a `type` field)
    Transport/                — HostTransport, ClientTransport protocols
  Tests/JeopardyKitTests/     — round trips + "no answer on the wire" checks

JeopardyCompanion/           — the iPhone app (iOS 17, Swift 6, iPhone only), links JeopardyKit
  JeopardyCompanionApp.swift in Views/ — @main; keeps the screen awake while in a room
  Services/
    LocalBonjourClientTransport.swift — `ClientTransport` over NWConnection + WebSocket
                                 (TCP_NODELAY, same `WireCodec` framing as the Host); takes a
                                 Bonjour service endpoint or a ws:// URL (tests). One instance =
                                 one connection
    LocalBonjourHostBrowser.swift — NWBrowser for `_jeopardy-host._tcp`: live `[DiscoveredHost]`
                                 (name, roomCode + protocolVersion from the TXT record) and a
                                 `problem` string when Local Network access is off
    PlayerSessionStore.swift  — @Observable: hosts, connection state, latest snapshot, saved
                                 playerID/name (seat reclaim), intent methods (buzz, choice,
                                 50:50, wager, Final answer), reconnect with backoff, silence
                                 watchdog, early-tap cooldown, score delta. No UIKit
    PracticeHost.swift        — Practice / Demo Mode: a fake `ClientTransport` with scripted
                                 scenes (all 5 buzzer states, choices + 50:50, the three Daily Double
                                 roles, board control, Final Jeopardy, reveal, podium)
  Theme/                      — CompanionColors (palette + `BuzzerStyle`, measured contrast),
                                 Haptics, Format
  Views/                      — JoinView, RoomView (header, screen choice), ScoreboardView,
                                 BuzzerView + BuzzerButton, ChoiceView, WagerView,
                                 FinalAnswerView, RevealView, SummaryView, LeaderboardView,
                                 ClueHeaderView, ScreenScroll
Config/JeopardyCompanion-Info.plist — NSBonjourServices (array key; merged into the generated plist)

Jeopardy/
  JeopardyApp.swift          — @main, registers SwiftData models
  Theme/
    JeopardyColors.swift      — palette, semantic text/state tokens (measured),
                                 Color(hex:) and Color.adaptive(light:dark:)
    Motion.swift              — Reduce Motion helpers (withMotionPreference)
  Models/
    Category.swift            — @Model column: title, rulesText, displayOrder,
                                 cascade relationship to its clues
    Clue.swift                — core @Model: one question/answer card (content
                                 only; has an `id` and an optional `category`)
    GimmickType.swift          — only the SwiftUI `tint` extension; the enum and
                                 `PlayerState` live in JeopardyKit
    BoardGridDensity.swift    — accessibility pref for board spacing
    BoardTheme.swift          — accessibility pref for board backdrop
                                 (Parchment / Broadcast) and everything that
                                 varies with it (incl. the clue-screen fill, the
                                 Host controls card and the Host pill)
    ClueDraft.swift            — value-type mirror of Clue's editable fields,
                                 used only by the editor (see §3)
  Services/
    GameSession.swift         — @Observable single source of truth for the game
                                 being played: opened clues, crossed-out options,
                                 50:50, players, scores, wagers + intent methods
    GameSession+Scoring.swift — automatic scoring (Wrong deducts, Reveal awards, ledgers for
                                 exact undo), Daily Double assignment + wager bounds, board control
    GameSession+Multiplayer.swift — the Host side of the wire protocol:
                                 `makeSnapshot(roomCode:for:)` (per-player view,
                                 secrets stripped), `handleClientMessage`, buzzer
                                 controls, per-player 50:50, Final Jeopardy stages
    LocalBonjourHostTransport.swift — `HostTransport` over NWListener + WebSocket,
                                 advertised as `_jeopardy-host._tcp` (TXT: roomCode,
                                 protocolVersion). Sockets/framing only
    MultiplayerHostCoordinator.swift — @Observable room: code, PIN, connection ->
                                 player map; validates join, routes messages to
                                 `GameSession`, broadcasts a scrubbed snapshot per
                                 player on every session change. Sends a clue's
                                 thumbnail once per connection; pings only when the
                                 transport leaves keepalive to the app
    ClueThumbnailer.swift     — ImageIO downscale to a small JPEG for phones
    SessionSnapshotStore.swift — reads/writes active_session.json (debounced
                                 snapshot of the above)
    CategoryStore.swift       — find/create a Category by title; remove empty ones
    MediaStore.swift          — attaches a video: <= 8 MB copied as-is, larger
                                 transcoded to .mp4 (AVAssetExportSession, 720p
                                 or 1080p, never upscaled, progress + cancel);
                                 `pruneOrphanedVideos` sweeps unreferenced files
    BoardStorage.swift        — export/import the whole board (NSSavePanel/
                                 NSOpenPanel, macOS-only): a portable .zip
                                 (board.json + Videos/, via /usr/bin/ditto) or
                                 an all-inline .json; load takes either.
                                 Format v4; v1–3 import via a legacy decoder.
                                 `deleteWholeBoard` is the one safe way to
                                 clear a board
  Views/
    ContentView.swift         — top-level layout: board + Final Jeopardy +
                                 player bar + toolbar
    BoardGridView.swift       — scrollable grid of categories × clue cards
    CategoryHeader.swift      — category tile: rename + rules popups
    EmptyBoardStateView.swift — entry-point tiles shown when board is empty
    HostRoomToolbarButton.swift — toolbar pill ("Host: Off" / "PIN 1234 • 3
                                 Connected") + popover: switch, PIN, players, kick
    PlayerView.swift          — one player chip + BottomPlayerBar
    SoundManager.swift        — plays "reveal_ding.mp3" from the bundle
    ClueCard/
      ClueCardView.swift        — the board tile's visuals only (points,
                                 opened state, theme outline)
      ClueTileView.swift        — interactive tile: NavigationLink + context
                                 menu + hover "⋯" menu + VoiceOver actions +
                                 delete confirmation
      HostPlayControlsView.swift — Host controls for phones on the clue screen:
                                 buzzers, locked-in counts / picks, Final stage
      ClueDetailView.swift      — the detail/edit screen: announcement ->
                                 question/media/multiple-choice -> reveal,
                                 plus the inline-edit swap
      Media/
        ClueMediaView.swift      — media-type dispatcher (image/video/
                                 audio, at most one per clue) +
                                 ExpandingClueImageView
      MultipleChoice/
        MultipleChoiceOptionsView.swift — tappable-options gameplay view
      Helpers/ImageCropView.swift, ChoiceLetter.swift
                                — ChoiceLetter stays here (not under
                                 MultipleChoice/) since ClueEditorView also
                                 depends on it
      Audio/, Video/, Lightbox/, Announcement/
      Edit/
        ClueEditorView.swift    — layout shell: adaptive 2-column split,
                                 status banner, toolbar, undo/save/cancel,
                                 General Info / Clue Type / Question&Answer
                                 sections
        SectionContainer.swift  — shared "title + help text + tinted
                                 background" wrapper used by every section
        MediaAttachmentSection.swift — file picker, drag & drop, paste,
                                 crop-sheet trigger (binds only to
                                 draft.media / draft.answerImageData)
        MultipleChoiceEditSection.swift — the "Multiple Choice (Optional)"
                                 toggle + option fields + correct-answer
                                 picker
        AddClueScreen.swift     — pushed screen, new-clue path only
    Gimmicks/
      GimmickBar.swift, GimmickBadgeView.swift
```

## 3. Key data-model decisions

Only the non-obvious rules that would cause a bug if violated:

- **`Category` is a model, and `Clue.category` is a relationship.** Rename is
  `category.title = …`; renaming to an existing title moves the clues into that
  category and deletes this one (`CategoryHeader.renameCategory()`). Columns sort
  by `displayOrder` (new = appended; import preserves file order; a legacy file
  gets A–Z). The Final Jeopardy clue has `category == nil` and
  `isFinalJeopardy == true`. A category with no clues is deleted automatically
  (`CategoryStore.removeEmptyCategories`). Matching a title is trimmed and
  case-insensitive, so "history" and "History" are one column.
- **Video ≠ image/audio storage.** `Clue.videoFileName: String?` stores only
  a filename; bytes live in `~/Library/Application Support/Jeopardy/Videos/`
  via `MediaStore` (a raw security-scoped URL wouldn't survive past the
  file-picker session in a sandboxed app). Image/audio are stored directly
  as `Data` via `@Attribute(.externalStorage)`. **Attaching a video**
  (`MediaStore.importVideo`, async): up to 8 MB it is a plain copy (container kept);
  larger is compressed to `<uuid>.mp4` with `AVAssetExportSession` (720p preset when the
  rotation-corrected source fits 1280x720, else 1080p; the presets don't upscale), written to
  a temp file and moved in, kept only if smaller (otherwise the original is stored and the
  editor says why). The editor shows progress with a Cancel button and disables Save meanwhile.
  A drop is first copied to a private temp file, because the drop provider's file only lives
  inside its callback. At launch `BoardStorage.pruneOrphanedVideos` deletes files in `Videos/`
  that no clue references (spares anything touched in the last hour, only plain files).
- **Content (SwiftData) vs. match state (`GameSession`).** `Clue` and `Category`
  hold only content. Opened clues, crossed-out options, 50:50 use, players,
  scores and Final Jeopardy wagers live in `GameSession`, keyed by `Clue.id` /
  `PlayerState.id`. Editing a clue's options clears that clue's crossed-out
  options and 50:50 lock (`clearChoiceState`); "Reactivate" resets a clue (or
  all); "Reset All Scores" only touches players.
- **Match state survives a relaunch** via `active_session.json` (inside the
  sandbox container's Application Support, next to `Videos/`). Saved ~250 ms
  after each change and when the app leaves the foreground. It holds opened
  clues, crossed-out options, 50:50 locks and players, **not** the active clue
  or buzzer state. On launch it is restored only if every clue ID in it exists
  on the loaded board; otherwise it is discarded. Replacing the board
  (`GameSession.resetForNewBoard`) clears clue-bound state and Final Jeopardy
  wagers, keeps the roster and scores, and rewrites the file with no clue IDs.
- **Final Jeopardy wagers live on `PlayerState`** (`finalWager`, `finalResult`),
  so resolving one player never double-applies a result. A resolved wager can't
  be changed until the result is undone.
- **`ClueDraft` is a plain value type**, not `@State` scattered across ~15
  variables. `ClueEditorView` operates only on a `ClueDraft` binding, never
  a live `Clue`/`ModelContext`, so undo/discard reduces to `draft != snapshot`
  and nothing writes to SwiftData until the Host explicitly saves.
  `MediaAttachment` (`.none/.image/.audio/.video`) makes "at most one
  medium" a type-level invariant instead of a convention.
- **Board export (`BoardStorage`) deliberately excludes players and all match
  state** — it saves the *board* (trivia content), not a session. Format v4 is
  `categories[] → clues[]` plus an optional `finalJeopardyClue`. It travels as a
  **.zip** (default: `board.json` at the root + `Videos/<name>` for only the videos a
  clue references; a clue says `videoFile: "Videos/<name>"`) or as a single **.json**
  (media inline as base64, no `videoFile`). Load sniffs the first bytes ("PK"), also accepts a
  zip wrapped in one folder (Finder's Compress), and treats the archive as untrusted: only the
  last path component of `videoFile` is used and symlinks / escapes are refused. Imported
  videos get fresh UUID names. Files from
  versions 1–3 still import: columns sort A–Z, the old opened/crossed-out/50:50
  fields are ignored (an old mid-game board imports unplayed). A file newer
  than v4 is refused with a message. Loading a board is destructive; UI
  confirms before wiping the current one.

- **Multiplayer: what a phone may know (`GameSession+Multiplayer.swift`).** Each
  player gets their OWN `GameSnapshot`. Never in it: any `answer` or
  `correctChoiceIndex` before reveal, raw video/audio (flags + a JPEG thumbnail
  instead), another player's multiple-choice pick, 50:50 eliminations, Final
  wager/answer/pick (visible only once the Host resolves that player), the Final
  question during the wager step, and Daily Double marks on unopened tiles (the LIVE
  clue's own `isDailyDouble` is sent, since it is on the Host's screen already). The
  DTO types have no field for these, so a projection bug can't leak them.
- **Buzzer** (`buzzersOpen`, `buzzedPlayerID`, `buzzQueue`, `lockedOutPlayerIDs`),
  all per showing of one clue (cleared on select/close). First buzz holds the
  floor; later buzzes queue in order and `PlayerBuzzerState` is derived from
  these, never stored. `markBuzzedAnswerWrong()` locks the player out and
  promotes the next, and deducts the clue's effective value (`dailyDoubleWager ?? points`);
  Reveal awards the player on the floor and gives them board control. See
  `GameSession+Scoring.swift` for the rules and the undo ledgers.
- **Daily Double** is assigned by the Host (`DailyDoubleSetupView` in the clue's controls card): a
  player plus a wager of $5…max(score, highest board value). No buzzer race; other phones are locked
  and told who answers for how much. **Board control** (`boardControllerPlayerID`, nil at the start and
  after Reset Board, persisted) is the last player to answer a buzzer clue correctly; the Host's
  player card shows "Your Pick" and the Host can override it from the card's context menu.
- **Per-player 50:50 is separate from the Host's shared one.**
  `personalEliminationsByClue[clue][player]` is what a phone's `useGimmick`
  writes; `eliminatedChoicesByClue` / `fiftyFiftyUsedClues` remain the Host's
  on-screen crossings. A phone sees the union of the shared set and its own.
  Reactivate / clearChoiceState / removePlayer / board replace clear it.
- **Phone picks** (`submittedChoicesByPlayer`, current clue only, not persisted)
  can be changed until reveal. Final Jeopardy has two steps
  (`finalJeopardyStage`: wagering then answering); the Host advances with
  `beginFinalJeopardyAnswering()`.
- **Handling a message returns replies for the SENDER only.** Everyone else
  learns from `takeBroadcasts()` (hints) and a fresh snapshot per player.

## 4. Design system reference

**Palette** (`Theme/JeopardyColors.swift`), chosen via the 60-30-10 rule and
validated for WCAG contrast. White-on-navy is 16:1; Saffron-on-navy is 8.7:1 (6.1:1 at the lighter gradient stop). Text/state colors outside the palette (correct/incorrect, gold, opened/completed fills, announcement backgrounds) are tokens in the same file, measured with WCAG + APCA — see CLAUDE.md for the table:

| Constant | Hex | Role |
|---|---|---|
| `.jeopardyBackground` | `#F7F5F0` Parchment | Board grid backdrop (60%) — scoped to `BoardGridView` only; rest of the app keeps system light/dark mode |
| `.jeopardyCard` | `#002147` Oxford Blue | Clue cards, active category headers (30%) |
| `.jeopardyCardHighlight` | `#123C69` | Gradient top-left stop only, never a standalone fill |
| `.jeopardyAccent` | `#E8B923` Saffron | Point values, small highlights only (10%) |
| `.jeopardyFinal` | `#4B2E83` Indigo Velvet | Final Jeopardy announcement only — reserved so it reads as a distinct occasion |

**Hermann grid mitigation** — the board's regular dark-card/light-background
grid triggers a Hermann-grid illusion (phantom grey blobs at intersections).
Current rule, in `BoardGridDensity.swift` + `ClueCardView`/`CategoryHeader`:
- **Comfortable** (default): 16pt corner radius, soft directional shadow,
  subtle gradient fill, and a blurred halo behind each card/header — blur
  bleeds color past the shape's edge, turning the hard boundary into a ramp.
- **Tight**: near-zero gaps (3pt spacing, 6pt radius, no halo) — removes the
  regular "streets" the illusion depends on instead of softening the edge.

**Broadcast theme** (`BoardTheme.swift`): a near-black navy backdrop drops the
card/backdrop contrast from 14.7:1 to ~1.2:1, which weakens the illusion at its
source; a 1pt lighter outline keeps cards visibly separate, and opened tiles
recede into the dark. Theme and density are independent and both live in the
toolbar's "Board Appearance" menu.

Both are valid, user-toggleable answers to the same problem — not one
"correct" fix. Wavy grid lines and shrinking the grid were considered and
rejected (they break category/point-row alignment the Host relies on, or
aren't compatible with Host-defined board size).

## 5. ⚠️ Unverified / needs confirmation in a real Xcode build

`xcodebuild` is available (see CLAUDE.md) and the project builds, but none of
the items below have been exercised in a running app or checked visually:

- **SwiftData migration (known failure).** A store written by the pre-refactor
  schema (`Clue.category: String`, `Players`, `CategoryInfo`) does **not** open
  under this version: `Cannot migrate store in-place: constraint violation`
  (checked on a store built from the old code). The failed open leaves the store
  untouched. Path: with the old build (a signed build of `22bedea`, so it uses the
  same sandbox container), **Save Board** (v3 file); move the old `default.store`,
  `-shm`, `-wal` out of
  `~/Library/Containers/com.gspwardhana.Jeopardy/Data/Library/Application Support/`
  in Finder (command-line tools are blocked there); run this build; **Load Board**.
  Done once, successfully, on 2026-12-07.
  Roster and scores are not part of a board file, so note them first.
  `JeopardyApp` still uses `.modelContainer(for:)`, so a failed open is a launch
  crash, not a friendly screen.
- **`.navigationBarBackButtonHidden(true)`** in `ClueEditorView` — intended
  to suppress the native back chevron on a macOS-hosted `NavigationStack`,
  but this modifier's behavior there (vs. its more established iOS/UIKit
  origin) hasn't been confirmed. Check for a duplicate/ghost back control.
- **`ViewThatFits` 700pt two-column breakpoint** in `ClueEditorView` — a
  starting guess, not measured against real window/device widths.
- **Undo granularity** — the undo stack snapshots on every `onChange(of:
  draft)`, so typing in Question/Answer pushes one snapshot per keystroke
  (character-level, not action-level). Also unverified: whether Cmd+Z is
  intercepted by `TextEditor`'s own native undo before reaching this
  handler while a text field has focus.
- **Save-validation regression check** — verify in Xcode that (a) the
  toolbar Save/Add button stays disabled with blank Q&A, (b) the discard
  dialog's "Save Changes" button is also disabled in that state, (c) no
  other call path can bypass `ClueDraft.isValid(...)`.

- **Hosting inside the App Sandbox.** The network layer was tested unsandboxed
  (the harness). The entitlements are confirmed on an ad-hoc signed build, but the
  sandboxed app has not been run: confirm the Local Network prompt appears, the
  Bonjour service is visible from another device (`dns-sd -B _jeopardy-host._tcp`),
  and a phone can connect.
- **Host multiplayer UI was rendered, not clicked** (toolbar pill/popover, buzzer
  buttons, ⌘B, Final button, confirmation on Stop). `ImageRenderer` draws buttons
  as placeholders, so the buttons themselves were never seen.

- **The iPhone app was never run as an app.** Both targets build with no warnings; the phone's
  transport and store were exercised against the real Host stack by `Tools/MultiplayerIntegration`
  (join, buzz, choice, 50:50, wager, Final answer, drop and reclaim, Practice), and every screen was
  rendered headlessly in light and dark (menus, text fields and buttons draw as placeholders).
  Not seen or tried: the Local Network prompt and a denied prompt, discovery on a real Wi-Fi, the
  touch-down buzz and its early-tap cooldown by hand, haptics, VoiceOver, Reduce Motion, Dynamic
  Type at large sizes, the keyboard over the wager/answer fields, rotating mid-clue, iPad.
- **Bonjour discovery from the harness is intermittent** (the phone's browser finds the Host in
  about half the runs from a CLI process on the dev Mac; when it does, the service-endpoint
  WebSocket join works). Cause unknown.

## 6. Known limitations

- Column order is `displayOrder` with no reorder UI yet; new categories append.
- Orphaned video files are swept once per launch (`pruneOrphanedVideos`), not while running.
- Save/Load of a .zip runs synchronously (a beachball for a very large board); only the
  transcode on attach has a progress UI.
- `NSColor`/`NSImage` usage is macOS-only and un-guarded throughout —
  fine while this is explicitly macOS-only, but needs `#if os(macOS)`
  treatment if ever extended to iOS/iPadOS directly (vs. a separate
  companion app).
- `isCategoryCompleted` in `BoardGridView` recomputes O(categories × clues)
  on every body evaluation — fine at current sizes, worth memoizing if
  boards grow much larger.
- `ImageCropView` is free-form aspect ratio only — no rotation, no locked
  aspect ratio.
- The discard-confirmation flow only intercepts the in-editor Cancel
  action, not the system's own back navigation away from `ClueDetailView`
  entirely while mid-edit.
- `EmptyBoardStateView` triggers off `categories.isEmpty` only — does not
  separately check whether a Final-Jeopardy-only clue exists.
- Announcement screens now use opaque palette-based backgrounds and measured
  icon colors, but have not been checked visually in a running app.

## 7. Backlog (iOS companion — built, unverified on a device)

Done (2026-12-07/08): the shared protocol package, the host-side game logic, the
Bonjour/WebSocket host transport, the coordinator, the sandbox network
entitlements, and Host UI for the buzzer, multiple choice and the Final stage
(see §2, §3). Still to do: a WebSocket relay transport for online
play; a `gameEnded` Host control (nothing calls `endGame` yet); a per-seat
reconnect token (a seat is reclaimed by `playerID`, which every player can see,
so anyone with the PIN can take another player's seat); a global PIN-guess
limiter (the limit is per connection, so a client can reconnect for 5 more tries).

- Done (2026-12-08): the iOS companion (§2), Host-controlled Daily Doubles, auto-scoring, board
  control, pinch-to-zoom for clue images. Still open there: a phone-side 50:50 for multiple-choice Final Jeopardy (the Host supports it), a
  per-seat reconnect token, running it on a device.
- Player team-ups (grouping multiple companion devices into one score).
- (Text-based Final Jeopardy answers: done in the companion, `FinalAnswerView`.)
