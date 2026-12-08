//
//  HostRoomToolbarButton.swift
//  Jeopardy
//
//  The Host's one place to run the room: a pill in the toolbar that always
//  says where hosting stands, and a popover with the switch, the PIN, and the
//  players with their connection state.
//
//  Design notes
//   - Visibility of system status (Nielsen #1): the pill reads "Host: Off" or
//     "PIN 1234 · 3 connected" without opening anything, and carries a symbol
//     as well as text, never colour alone (WCAG 1.4.1).
//   - Error prevention (#5): stopping while phones are connected asks first;
//     kicking and PIN changes don't (both are cheap to undo).
//   - Outside the board grid this follows the system light/dark appearance
//     (CLAUDE.md rule 5), so only adaptive tokens are used.
//

import SwiftUI
import JeopardyKit

struct HostRoomToolbarButton: View {
    @Environment(GameSession.self) private var session
    @Environment(MultiplayerHostCoordinator.self) private var host

    @AppStorage(BoardTheme.storageKey) private var boardThemeRaw: String = BoardTheme.parchment.rawValue
    private var theme: BoardTheme { BoardTheme(rawValue: boardThemeRaw) ?? .parchment }

    @State private var isShowingPopover = false
    @State private var isConfirmingStop = false

    private var connectedCount: Int { host.connectedPlayerIDs.count }

    private var pillTitle: String {
        if host.isStarting { return "Host: Starting…" }
        guard host.isHosting else { return "Host: Off" }
        return "PIN: \(host.roomPIN) • \(connectedCount) Connected"
    }

    var body: some View {
        Button {
            isShowingPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: host.isHosting ? "antenna.radiowaves.left.and.right" : "antenna.radiowaves.left.and.right.slash")
                    .accessibilityHidden(true)
                Text(pillTitle)
                    .monospacedDigit()
            }
            .font(.callout.weight(.medium))
            .foregroundStyle(theme.barText)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            // Theme surface + edge + text (BoardTheme): the words keep full
            // text contrast; the green edge is a second cue next to the words
            // and symbol, and every edge is >= 3:1 (WCAG 1.4.11).
            .background(Capsule().fill(theme.hostPillFill(hosting: host.isHosting)))
            .overlay(Capsule().strokeBorder(theme.hostPillEdge(hosting: host.isHosting), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(host.isHosting
              ? "Hosting a room for phones on this network. Click to see the PIN and players."
              : "Let players join from their phones. Click to start hosting.")
        .accessibilityLabel(host.isHosting
                            ? "Hosting. PIN \(host.roomPIN.map(String.init).joined(separator: " ")). \(connectedCount) players connected."
                            : "Hosting is off")
        .accessibilityHint("Opens the room controls")
        .popover(isPresented: $isShowingPopover, arrowEdge: .bottom) {
            HostRoomPopover(isConfirmingStop: $isConfirmingStop)
                .environment(session)
                .environment(host)
        }
        .confirmationDialog(
            "Stop hosting?",
            isPresented: $isConfirmingStop,
            titleVisibility: .visible
        ) {
            Button("Stop Hosting", role: .destructive) { host.stopHosting() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("\(connectedCount) connected player\(connectedCount == 1 ? "" : "s") will be disconnected. Their seats and scores are kept, and they can rejoin when you host again.")
        }
    }
}

private struct HostRoomPopover: View {
    @Environment(GameSession.self) private var session
    @Environment(MultiplayerHostCoordinator.self) private var host
    @Binding var isConfirmingStop: Bool

    private var hostingBinding: Binding<Bool> {
        Binding(
            get: { host.isHosting || host.isStarting },
            set: { wantsOn in
                if wantsOn {
                    Task { await host.startHosting() }
                } else if host.connectedPlayerIDs.isEmpty {
                    host.stopHosting()
                } else {
                    isConfirmingStop = true
                }
            })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("Host a room", isOn: hostingBinding)
                .toggleStyle(.switch)
                .font(.headline)
                .disabled(host.isStarting)

            if let error = host.listenerError {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(Color.jeopardyIncorrect)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if host.isHosting {
                credentials
                Divider()
                playerList
            } else {
                Text("Players on the same Wi-Fi can join from their phones with a 4-digit PIN. Nothing is shared until you switch this on.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(width: 340)
    }

    // MARK: Room code and PIN

    private var credentials: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 24) {
                credential("PIN", value: host.roomPIN)
                credential("Room", value: host.roomCode)
                Spacer(minLength: 0)
            }
            Button {
                host.regeneratePIN()
            } label: {
                Label("New PIN", systemImage: "arrow.triangle.2.circlepath")
            }
            .help("Make a new PIN. Players already connected stay connected; new joins need the new PIN.")
            Text("Phones find this Mac automatically. A new PIN keeps new players out, and doesn't disconnect anyone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func credential(_ title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 30, weight: .bold, design: .monospaced))
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(value.map(String.init).joined(separator: " "))")
    }

    // MARK: Players

    private var playerList: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Players").font(.subheadline.weight(.semibold))
            if session.players.isEmpty {
                Text("No players yet. They appear here when they join.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(session.players) { player in
                let online = host.isPlayerConnected(player.id)
                HStack(spacing: 8) {
                    Image(systemName: online ? "checkmark.circle.fill" : "moon.zzz.fill")
                        .foregroundStyle(online ? Color.jeopardyCorrect : Color.secondary)
                        .accessibilityHidden(true)
                    Text(player.name).lineLimit(1)
                    Spacer()
                    Text(online ? "Connected" : "Offline")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if online {
                        Button {
                            host.disconnect(player: player.id)
                        } label: {
                            Image(systemName: "person.crop.circle.badge.xmark")
                        }
                        .buttonStyle(.borderless)
                        .help("Disconnect \(player.name). Their seat and score are kept.")
                        .accessibilityLabel("Disconnect \(player.name)")
                    }
                }
                .accessibilityElement(children: .contain)
            }
            Text("Players added with + in the player bar play on this Mac and never show as connected.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
