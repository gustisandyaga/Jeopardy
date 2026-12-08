# CLAUDE.md — Jeopardy (macOS host app + iOS companion)

Solo SwiftUI + SwiftData project: a Jeopardy-style board game run by one Host
on a Mac, with an iPhone companion app (`JeopardyCompanion/`) that is each
player's buzzer. Read `Jeopardy/PROJECT.md` for the architecture map and
data-model rules; this file covers how to *work* here and, above all, the design rules.

## Build & verify

Xcode is installed; you can and should compile. (PROJECT.md §5 claims no
compiler is available. That is stale.)

```bash
xcodebuild -project Jeopardy.xcodeproj -scheme Jeopardy \
  -destination 'platform=macOS' -derivedDataPath <scratchpad>/dd \
  CODE_SIGNING_ALLOWED=NO build
```

- iOS companion (target `JeopardyCompanion`, iOS 17, Swift 6; Xcode has since written shared schemes
  under `Jeopardy.xcodeproj/xcshareddata/`, the commands below work either way):
  `xcodebuild -project Jeopardy.xcodeproj -scheme JeopardyCompanion -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratchpad>/dd-ios CODE_SIGNING_ALLOWED=NO build`.
  Building it rewrites the TRACKED `Jeopardy.xcodeproj/xcuserdata/…/xcschememanagement.plist`
  (scheme order hints); `git checkout --` it, it is not part of the work.
- Shared package: `swift test --package-path Packages/JeopardyKit` (Swift Testing).
  The app target links it as a local package, so `xcodebuild` builds it too.
  Wire-format or DTO changes need a test in `ProtocolRoundTripTests`.
- A green build is not a visual check. For anything touching color, spacing,
  or the board grid, say plainly that it was not eyeballed unless you ran the
  app and looked. Never claim an illusion is fixed from code alone.
- The project uses a `PBXFileSystemSynchronizedRootGroup`: new files under
  `Jeopardy/` are picked up automatically. Never hand-edit `project.pbxproj`
  to add a file. (One exception was made, on request, to link the local package
  `Packages/JeopardyKit`: a package reference + product dependency, 20 lines.)
- Multiplayer integration test: `Tools/MultiplayerIntegration/run.sh` (real
  transport + coordinator + `GameSession` over localhost WebSockets; exit 0 =
  all checks pass). The app has no test target, so it symlinks the app's source
  files; a NEW app file those depend on must be symlinked in too. Run it after
  touching `LocalBonjourHostTransport`, `MultiplayerHostCoordinator`, `GameSession+Multiplayer` or
  `GameSession+Scoring` (also symlinked; `ScoringChecks.swift` covers auto-scoring, Daily Double and
  board control on the real stack). It also compiles the phone's `LocalBonjourClientTransport`,
  `LocalBonjourHostBrowser`, `PlayerSessionStore` and `PracticeHost` (symlinked from
  `JeopardyCompanion/Services/`, so those four must stay UIKit-free) and drives them against the real
  Host stack (`ClientChecks.swift`). Its Bonjour section is best-effort: on this Mac the browser
  finds the service in roughly half the runs and the section prints `skip` otherwise; it is
  never a failure.
- The Host app (`Jeopardy/`) is macOS only: `NSColor`/`NSOpenPanel` are used unguarded on purpose. The phone app is a separate iOS target that links only JeopardyKit.
- Don't commit unless asked. `project.pbxproj` often shows Xcode-upgrade noise
  (`LastUpgradeCheck`, `DEAD_CODE_STRIPPING`); leave it out of unrelated work.

## Design philosophy (the point of this project)

This project is a deliberate exercise in applying **Nielsen's 10 usability
heuristics** and **Gestalt principles**, while meeting **WCAG 2.x** and
**APCA** color contrast. Treat those as requirements, not decoration.

- Every UI change should be justifiable under a named heuristic or principle.
  Existing code documents this in comments (e.g. "Nielsen #4 consistency",
  "Gestalt common region", "Fitts's Law", "WCAG 1.4.10 Reflow"). Keep doing
  that, but briefly: say *why* in one or two lines, not a paragraph.
- **Error prevention / user control (Nielsen #3, #5):** destructive actions get
  a confirmation; edits go through `ClueDraft` so they are undoable and
  discardable. Never write to SwiftData from the editor before an explicit Save.
- **Recognition over recall (#6):** don't hide primary actions only in context
  menus or tooltips; surface them visibly too.
- **Don't encode state in color alone (WCAG 1.4.1).** Existing good pattern:
  opened tile = checkmark + strikethrough + grey; result = text label + color.
- **Gestalt is not "make everything uniform".** Group with common region and
  proximity, but keep differentiation where it carries meaning (see the header
  comment in `EmptyBoardStateView`).
- Use the theme constants in `Theme/JeopardyColors.swift`. Don't add new raw
  `.green/.yellow/.orange/.blue` literals (there are ~35 already; see debt below).

## Color & contrast rules

Contrast is checked with **both** metrics. WCAG 2.x ratio alone is not enough
(it is polarity-blind and over-rates some dark-blue/saturated pairs). APCA Lc
is the second opinion.

| Text role | WCAG | APCA \|Lc\| |
|---|---|---|
| Body text | ≥ 4.5:1 | ≥ 75 (≥ 60 acceptable for large/bold) |
| Large text (≥ 24px, or ≥ 19px bold) | ≥ 3:1 (aim 4.5) | ≥ 60 |
| Incidental / disabled-state text | no formal floor, but keep ≥ 3:1 | ≥ 45 |
| Non-text UI boundaries (WCAG 1.4.11) | ≥ 3:1 | n/a |

Rules:

1. **Semi-transparent foregrounds must be computed after compositing.**
   `white.opacity(0.6)` on a translucent grey over parchment is *not* white on
   grey. Blend against the real backdrop first, then measure. Several current
   bugs come from skipping this.
2. **SwiftUI system colors (`.green`, `.yellow`, `.orange`, `.mint`) are tuned
   for dark and mid backgrounds and fail on white/parchment.** Don't use them
   for text in light mode. Use a defined palette color, or a darker variant.
3. **Text on a gradient: measure the worst stop**, not the average.
4. Never use `jeopardyAccent` (Saffron) as text on parchment (1.7:1) or as a
   large fill. It is for point values on navy only.
5. `jeopardyBackground` (Parchment) is scoped to the board grid only; the rest of
   the app follows system light/dark mode. Anything outside the grid must work in
   both. Exception, by `BoardTheme`: under **Broadcast** the whole window is dark
   (`ContentView` sets `.preferredColorScheme(theme.barColorScheme)`) and the clue
   screen fills with `clueScreenFill`, so toolbar text, system controls and adaptive
   tokens all resolve for dark. New screens under Broadcast get this from the window;
   give them `theme.clueScreenFill` as a background if they fill the content area.
6. When you change a color, **re-run the contrast math** and put the numbers in
   your reply. A small script (WCAG relative luminance + APCA 0.0.98G) is enough;
   write it in the scratchpad, not the repo.

### Measured values (palette hexes exact; system window colors approximated as #FFFFFF/#ECECEC light, #2B2B2B dark)

All of these live in `Theme/JeopardyColors.swift`. Use them instead of raw system colors.

| Role | Token | WCAG | APCA \|Lc\| |
|---|---|---|---|
| White on Oxford Blue (header/card text) | `jeopardyCard` | 16.05 | 105 |
| Saffron on Oxford Blue → on `#123C69` (points) | `jeopardyAccent` | 8.71 → 6.07 | 66 → 60 |
| Opened tile text/check, on `#C4C2BB`–`#BDBBB4` | `jeopardyOpenedText` | 6.6–7.1 | 60–64 |
| Completed header, white on `#566173`–`#4A5463` | `jeopardyCompleted*` | 6.3–7.7 | 86–91 |
| Correct (answer reveal, results) | `jeopardyCorrect` | 5.6–6.8 light, 7.9 dark | 71–83 light |
| Incorrect | `jeopardyIncorrect` | 6.2–7.3 light, 5.1 dark | 72–84 light, 45 dark |
| Gold (Daily Double label, Final star, play button) | `jeopardyGold` | 5.4–6.4 light, 10.0 dark | 70–82 light |
| Amber text (Multiple People label) | `jeopardyAmberText` | 5.5–6.5 light, 6.9 dark | 70–81 light |
| Announcement icons on navy/indigo | `color` in `AnnouncementKind` | 5.3–9.3 | 53–70 |
| "Show Clue" button, navy on Saffron | — | 8.71 | 66 |
| Empty-state tile glyph, white on tint | `jeopardyTile*` | 6.1–16 | 85–105 |
| Broadcast bar text (Final footer, player bar), white on `#0A1A2E` | `jeopardyBroadcastBar` | 17.5 | 106 |
| Broadcast bar secondary text, `#A9BBD3` on bar / on player card | `jeopardyBroadcastSecondaryText` | 9.0 / 7.6 | 63 / 61 |
| Broadcast player card, white on `#14283F` | `jeopardyBroadcastPlayerCard` | 15.0 | 105 |
| Broadcast card outline `#3B6EA5` vs bar (1.4.11) | `jeopardyBroadcastEdge` | 3.3 | n/a |
| Host controls card (white / `#A9BBD3` on `jeopardyBroadcastPlayerCard`) | `controlPanelFill/Edge` | 15.0 / 7.6 | 105 / 61 |
| Host controls card outline `#3B6EA5` vs Broadcast backdrop (1.4.11) | `controlPanelEdge` | 3.7 | n/a |
| Host pill, Broadcast: white on `#14283F`; edge `#5FD97A` / `#A9BBD3` vs `#000C1D`–`#2B2B2B` | `hostPillFill/Edge` | 15.0; 7.9–10.9 / 7.2–10.0 | 105; 66–69 / 61–65 |
| Host pill, Parchment: primary on tinted fill; edge vs toolbar | `hostPillFill/Edge` | 10.2 / 7.2 (text), edge 5.8 / 7.9 (light / dark) | 76 |
| Parchment bar, system label colors (approx. `#ECECEC` / `#2B2B2B`) | system | primary 12.8 / 10.6, secondary 4.6 / 5.4 | primary 91 / 83, secondary 66 / 47 |

Known remaining below-target: secondary (caption) text on the bars is Lc 61–66
in light/Broadcast and 47 on a dark system bar (fine for incidental text, below
the 75 body target); red in dark mode is Lc 45 (fine for incidental
text, below 60 for body); white announcement title was not re-measured against
the new opaque backgrounds beyond the ≥ 10:1 figures for white on indigo/navy.
The old failures (green answer text 2.2, yellow 1.5, opened-tile text 1.5,
completed header 2.5–3.0, indigo-on-indigo icon 1.7–2.8, white on orange 2.2)
were fixed by introducing these tokens.

PROJECT.md used to claim "all pairings pass AAA, ≥ 8.7:1". That was only true for
Saffron on the darkest navy and white on navy; don't restore it.

## The Hermann grid problem (read before touching the board)

The board is a regular grid of dark cards on a light backdrop, which is the
textbook trigger for the Hermann grid illusion (grey ghost blobs at the
intersections between cards). Chasing high WCAG/APCA contrast pushes the
*wrong* way here: the illusion's strength scales with the luminance difference
between blocks and the "streets" between them, and the card/backdrop pair is at
14.7:1.

Established facts and decisions (don't re-litigate without new evidence):

- Mitigations in place: rounded corners, a soft directional shadow (low
  opacity, offset downward so adjacent shadows don't stack at corners), a
  subtle gradient fill, and a blurred halo behind each card (Comfortable
  density only). **Tight density** removes the streets entirely (3pt gaps) and
  is the strongest fix. Both are Host-toggleable on purpose.
- **Broadcast theme (shipped)** lowers the card/backdrop gap from 14.7:1 to
  ~1.2:1 — the strongest lever short of Tight density. Not yet A/B tested with
  someone who sees the illusion strongly; ask before declaring it solved.
- Rejected: wavy grid lines and shrinking the grid (break row/column alignment
  the Host relies on).
- **Text contrast and card-vs-backdrop contrast are separate requirements.**
  WCAG 1.4.11 needs ~3:1 for a boundary that identifies a component, not 14:1.
  The text *inside* the card must stay high-contrast; the *backdrop* is free to
  move closer to the card. Lowering card/backdrop contrast (a mid-tone backdrop,
  or cards and backdrop in the same hue family) is the principled lever that
  reduces the illusion without touching any text-contrast guarantee. Prefer it
  over adding more blur/shadow.
- Don't add anything with sharp 90° corners aligned to the grid; don't add
  hairline grid dividers (those create bright/dark streets, which is worse).
- Don't "fix" the illusion by making the grey ghost *real* (e.g. a visible
  fill between cards). Any change to board spacing/radius/backdrop must still
  work in both densities.

## Accessibility conventions (all in place — keep them)

- **Board theme.** Anything drawn on the board backdrop asks `BoardTheme`
  (`Models/BoardTheme.swift`): backdrop, text on it, card outline, opened-tile
  and completed-header fills. Don't hard-code `.black`/Parchment-dependent
  colors in board views. Two themes: Parchment (light) and Broadcast (near-black
  navy, ~1.2:1 against the cards, thin outline carries each card's edge).
  The **Final Jeopardy footer and the player bar** use the theme's `barFill`,
  `barText`, `barSecondaryText`, `playerCardFill/Edge` and `.barColorScheme(of:)`:
  Parchment keeps following the system appearance (rule 5), Broadcast is a fixed
  dark bar and forces the dark color scheme on its subtree so system controls and
  the adaptive text tokens match.
- **Motion.** Never call `withAnimation` / `.transition(.move…)` / `.scaleEffect`
  directly for UI effects. Read `\.accessibilityReduceMotion` and use
  `withMotionPreference(reduceMotion:)` / `.slideAndFade(edge:reduceMotion:)`
  from `Theme/Motion.swift`. Reduce Motion removes movement and scaling (slides,
  springs, hover grow, zoom-reset) and keeps simple fades. Content and layout
  never change.
- **VoiceOver.** Every icon-only button gets `.accessibilityLabel` (`.help` is
  only a tooltip). Decorative icons get `.accessibilityHidden(true)`. Board
  tiles are one element ("$400, History" / value "Opened") with custom actions
  (Edit / Reactivate / Delete) because VoiceOver can't right-click or hover.
- **Tile actions are discoverable three ways**, from one shared `actionButtons`
  in `ClueTileView`: right-click, hover "⋯" menu, VoiceOver actions. The "⋯"
  menu is a SIBLING of the NavigationLink, not inside its label; putting it
  inside would let a click also open the clue and fire the link's
  simultaneous tap gesture (which sets `activeClue`/`selectedPoints`).
- **Reactivate.** Playthrough state is no longer on `Clue`; it lives in
  `GameSession` (`openedClueIDs`, `eliminatedChoicesByClue`,
  `fiftyFiftyUsedClues`). `GameSession.reactivateClue(_:)` / `reactivateAll()`
  reset exactly those. If a new per-clue playthrough field is added, add it to
  both. Reactivate All (toolbar) never touches players/scores. The board
  export no longer contains any playthrough state.

## Known debt

1. **Interaction not exercised.** Hover menu, context menu, confirmation
   dialogs, the Appearance menu and Reactivate All have been built and
   reviewed, not clicked: no UI automation is available. Verify by hand.
2. Keyboard-only users can't reach the hover "⋯" menu (it's `opacity 0` until
   hovered; VoiceOver has the custom actions instead). A focus-visible state
   would fix that.
3. The Broadcast opened tile's outline is 2.6:1 (deliberately dim, below the
   3:1 boundary guidance); the check + struck-through text carry the state.
4. Red in dark mode is Lc 45 (fine for incidental text, below 60 for body).
5. Many views still lack accessibility review beyond the controls listed
   above (e.g. the editor's text fields rely on placeholder labels).
6. ~~Final Jeopardy footer was a light strip under Broadcast.~~ Fixed: footer
   and player bar are themed. The Host reported a general click-through OK on
   2026-12-07; the native text fields (player name, wager) in the dark bar were
   not individually confirmed (`ImageRenderer` can't draw them).
7. Match state (opened tiles, scores, wagers) is restored from
   `active_session.json` on launch. Restore, the debounce and the
   board-replaced reset were tested in a harness; relaunch restore was not
   individually confirmed in the running app.
8. Replacing the board (Load Board, Clear Board, Reset Board) keeps the player
   roster and scores and clears everything tied to the old clues. Say so if you
   change it.

## iOS companion conventions (`JeopardyCompanion/`)

- **Layout:** `Services/` (transport, browser, `PlayerSessionStore`, `PracticeHost`), `Theme/`
  (`CompanionColors` with the measured numbers in its header, `Haptics`, `Format`), `Views/`.
  The target is a `PBXFileSystemSynchronizedRootGroup`: new files are picked up. The Info.plist
  fragment (`NSBonjourServices`, an array, which `INFOPLIST_KEY_*` can't express) lives in
  `Config/JeopardyCompanion-Info.plist`, OUTSIDE the folder so it is not copied as a resource.
- **The store is the only thing that talks to a transport.** Views call `PlayerSessionStore`
  intent methods; the snapshot is the source of truth (the only local guesses are
  `optimisticChoice` and the early-tap cooldown). No UIKit in `Services/`: haptics and the
  idle timer belong to views / the app.
- **Buzzer states differ in five ways** (fill luminance, symbol, word, border, haptic), never
  colour alone. A new state or colour goes through `BuzzerStyle` and gets its contrast measured.
- **Daily Doubles are Host-controlled; the phone never wagers.** The Host assigns the player and the
  wager (`GameSession.assignDailyDouble`, `DailyDoubleSetupView`), both travel in the snapshot
  (`dailyDoublePlayerID`, `dailyDoubleWager`), and the phone derives `DailyDoubleRole`
  (none / waitingForHost / you / other). `submitWager` stays Final-only. The phone reads "is a Daily
  Double" from `CluePromptDTO.isDailyDouble`, NOT from the board tile: a tile is only marked once
  played (after the reveal), so a live phone would never see it (the harness caught this).
- **Auto-scoring (Host).** Wrong / Next deducts the effective value (`dailyDoubleWager ?? points`) from
  the player on the floor and locks them out; Reveal awards the player on the floor and gives them
  board control (`boardControllerPlayerID`), or nothing if nobody holds the floor; multiple choice is
  +/- per pick and doesn't move control; Final is never auto-scored. Everything is a ledger in
  `GameSession+Scoring.swift` so Hide Answer, Unlock, Reset Buzzers and re-assigning a Daily Double
  undo it exactly. Manual +/- still works. Don't add a new way to change a score without a ledger entry.
- **Wire economy (step 5 prep).** A clue's thumbnail (~100 KB) is sent once per clue per connection:
  the coordinator omits `imageThumbnailData` on repeat snapshots (`hasImage` stays true) and
  `PlayerSessionStore` caches the bytes by clue id, so views keep reading
  `snapshot.activeClue.imageThumbnailData`. The `welcome` is the first snapshot (no duplicate after it).
  Anything new that is big and unchanging per clue should follow the same pattern.
- **Keepalive belongs to the transport** (`HostTransport` / `ClientTransport.keepaliveOwner`): `.application`
  (the LAN default) gets the Host's `ping` + silence timeout and the phone's watchdog; `.transport` (a relay
  that auto-answers a text "ping", PracticeHost) gets neither and MUST report a dead link itself.
- **Dynamic colours must be `@Sendable`.** The target defaults to `@MainActor`, and UIKit resolves a
  `UIColor { traits in … }` off the main thread; an unannotated closure traps with
  `_dispatch_assert_queue_fail` (Swift 6). See `Color.adaptive` in `CompanionColors.swift`.
- **The Host allows a personal 50:50 only before the player has picked.** `canUseFiftyFifty` encodes it.
- **`ScreenScroll`** is a `ScrollView` unless `\.rendersStatically` is set; use it instead of a
  bare `ScrollView` so the render harness below can see the content.
- **Practice / Demo Mode** (`PracticeHost`) is a fake `ClientTransport` with scripted scenes, so
  reviewers without a Mac can see every state. Never persists a seat.

## Verifying visuals without the screen

The user has **declined Screen Recording and System Events (Apple Events)
permissions**. Don't request them or work around them (`screencapture`,
`osascript` UI scripting). To check how something actually looks, compile the
real view files into a throwaway command-line harness in the scratchpad and
render them with SwiftUI `ImageRenderer` to PNG (use an in-memory
`ModelContainer`, set `\.colorScheme` for light/dark, then Read the PNGs). That
needs no permissions and caught three bugs the contrast math missed: a drop
shadow smearing text, a glow showing through a knocked-out "2" glyph, and
`.disabled` greying every multiple-choice row after reveal.

For the iPhone app: compile `JeopardyCompanion/**/*.swift` (minus the `@main` file) plus a render
`main.swift` with `xcrun swiftc -sdk iphonesimulator -target arm64-apple-ios17.0-simulator
-swift-version 6 -default-isolation MainActor`, link `JeopardyKit.o` from the iOS derived-data
build, boot a simulator headlessly (`xcrun simctl boot`) and run it with `xcrun simctl spawn
<udid> <binary> <outdir>`. Set `\.rendersStatically` (see `ScreenScroll`). Menus, text fields and
buttons render as yellow placeholders, as on the Mac.

Caveats: `ImageRenderer` won't draw ScrollView/NavigationStack/popovers
reliably, so compose the pieces by hand. Running the unsigned build also uses
an unsandboxed store at `~/Library/Application Support/default.store`, not the
real container; back it up before launching and restore after.

## Companion app: not verified yet (2026-12-08)

The iPhone app was built (both schemes, 0 warnings), driven end to end against the real Host stack
over WebSockets (harness), and rendered headlessly in light and dark. It has NOT been run as an app,
tapped, heard (haptics), read with VoiceOver, put through the Local Network prompt, or used on a real
Wi-Fi with a real Mac. Say so until someone has.

## Update log (`Doc/`)

Keep a dated record of each working session in `Doc/<YYYY-MM-DD>-update.md`
(repo root, outside the Xcode source folder so it never affects the build).
At the end of a session that changed the app, add or extend that day's file:
what changed and why, files touched, decisions and rejected alternatives,
bugs found, **verification status** (built / rendered / actually clicked / not
tested), and known gaps. Lead with the commit hash if one exists. If two
sessions land on the same date, append a `## Later update` section instead of
creating a second file. Don't duplicate rules from this file; link to them.

## Code conventions

- Match the surrounding style: SwiftUI, `// MARK:` sections, file header
  comment explaining the file's job, comments explain *why*.
- Editor state lives in `ClueDraft` (value type); views under `Edit/` bind to it
  and never touch a live `Clue`/`ModelContext`.
- Category is a SwiftData `@Model` (`Models/Category.swift`) related to `Clue`
  (`clue.category`, `category.clues`, cascade delete). Renaming is one
  assignment; renaming to an existing title merges the two. The editor's
  `ClueDraft.category` stays a plain title `String`; Save resolves it with
  `CategoryStore.resolve` (trimmed, case-insensitive). An emptied category is
  removed by `CategoryStore.removeEmptyCategories`.
- `PlayerState`, `FinalResult` and `GimmickType` live in JeopardyKit: add
  `import JeopardyKit` where used. Anything that goes to a phone must be built
  in `GameSession+Multiplayer.swift` from the DTOs in the package, which have no
  answer field by design. Never add `answer`/`correctChoiceIndex` to
  `CluePromptDTO`, and strip any new per-player secret in `makeSnapshot`.
- Content (SwiftData: `Category`, `Clue`) and match state (`GameSession`:
  opened clues, crossed-out options, 50:50, players, scores, wagers) are split;
  don't mix. Views never mutate `GameSession` properties directly, they call its
  intent methods. Don't use `ModelContext.delete(model:)` on `Clue`: SwiftData
  refuses the batch delete while clues reference a category. Use
  `BoardStorage.deleteWholeBoard`.
- Gimmicks UI (`GimmickBar`) is intentionally hidden in `PlayerView`; leave it.
- **Hosting.** `LocalBonjourHostTransport` (sockets, framing, `WireCodec`; one
  instance = one hosting run) and `MultiplayerHostCoordinator` (room code, PIN,
  connection -> player map; `@Environment(MultiplayerHostCoordinator.self)`,
  injected next to `GameSession` in `ContentView`). The coordinator checks
  `join.roomCode` and `join.pin` (`.wrongRoom` / `.invalidPIN`, connection dropped
  after 5 failures); the session never sees either. Do NOT call
  `broadcastSnapshots()` from views: it re-subscribes itself via
  `withObservationTracking`, so any change a snapshot reads is broadcast
  automatically. A new piece of state a phone must see only has to be read by
  `makeSnapshot`. Disconnect keeps the seat (`isConnected = false`); the Host's
  "Kick" is a disconnect, and a new PIN is what keeps someone out.
- The sandbox network entitlements are build settings
  (`ENABLE_INCOMING/OUTGOING_NETWORK_CONNECTIONS = YES`), not an entitlements
  file; `NSLocalNetworkUsageDescription` is `INFOPLIST_KEY_…`. `NSBonjourServices`
  is only needed by the phone app that browses, not by this advertiser.
- Several file headers are duplicated (an auto-generated "Created by" block
  followed by a hand-written one) and some comments reference renamed files
  (`ClueFormView`, `ClueCard.swift`). Fix opportunistically, don't do a sweep.
- Update `Jeopardy/PROJECT.md` when architecture or design rules change, and
  correct its stale claims (§4 contrast claim, §5 "no compiler") when you're there.
