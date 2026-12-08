//
//  JoinView.swift
//  JeopardyCompanion
//
//  The front door: find the Mac, say who you are, type the PIN from the Host's
//  screen, join. Or try everything offline with Practice / Demo Mode.
//
//  - The list of games is live (Bonjour); you never type an address.
//  - One game found -> it is selected for you (fewer steps).
//  - A wrong PIN is shown next to the PIN field, in words with an icon, and the
//    field keeps what was typed so a one-digit slip is one edit.
//  - Practice is a visible button, not a hidden gesture (Nielsen #6, #7).
//

import SwiftUI
import UIKit
import JeopardyKit

struct JoinView: View {
    let store: PlayerSessionStore

    @State private var selectedHostID: String?
    @State private var pin = ""
    @FocusState private var focus: Field?
    private enum Field { case name, pin }

    private var browser: LocalBonjourHostBrowser { store.browser }
    private var selectedHost: DiscoveredHost? {
        browser.hosts.first { $0.id == selectedHostID } ?? (browser.hosts.count == 1 ? browser.hosts.first : nil)
    }
    private var trimmedName: String { store.playerName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isConnecting: Bool { store.connectionState == .connecting || store.connectionState == .joining }
    private var canJoin: Bool {
        !trimmedName.isEmpty && pin.count == 4 && selectedHost?.roomCode != nil
            && selectedHost?.isIncompatible == false && !isConnecting
    }

    var body: some View {
        ScreenScroll {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Jeopardy Companion").font(.largeTitle.weight(.heavy)).accessibilityAddTraits(.isHeader)
                    Text("Your phone is your buzzer.").font(.title3).foregroundStyle(.secondary)
                }

                if let failure = store.joinFailure, !failure.isPINProblem {
                    errorBanner(failure.message)
                }

                nameSection
                gamesSection
                pinSection

                Button {
                    guard let host = selectedHost else { return }
                    focus = nil
                    store.join(host: host, name: trimmedName, pin: pin)
                } label: {
                    HStack(spacing: 10) {
                        if isConnecting { ProgressView().tint(.white) }
                        Text(isConnecting ? "Connecting…" : "Join game").font(.title3.weight(.bold))
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.companionAction)
                .disabled(!canJoin)

                if !canJoin && !isConnecting { Text(whatIsMissing).font(.footnote).foregroundStyle(.secondary) }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("No Mac nearby?").font(.headline)
                    Text("Practice / Demo Mode is an offline game. Try every buzzer state, multiple choice with 50:50, wagers and Final Jeopardy.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Button {
                        focus = nil
                        store.startPractice()
                    } label: {
                        Label("Practice / Demo Mode", systemImage: "gamecontroller.fill")
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 52)
                    }
                    .buttonStyle(.bordered)
                    .tint(Color.companionInfo)
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { store.startBrowsing() }
        .onChange(of: browser.hosts) { _, hosts in
            if let id = selectedHostID, !hosts.contains(where: { $0.id == id }) { selectedHostID = nil }
        }
    }

    // MARK: - Sections

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Your name").font(.headline)
            @Bindable var store = store
            TextField("Name shown to other players", text: $store.playerName)
                .textContentType(.nickname)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .focused($focus, equals: .name)
                .onSubmit { focus = .pin }
                .onChange(of: store.playerName) { _, new in if new.count > 24 { store.playerName = String(new.prefix(24)) } }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
        }
    }

    private var gamesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Games on this Wi-Fi").font(.headline)
                Spacer()
                if browser.isSearching && browser.hosts.isEmpty { ProgressView() }
            }
            if let problem = browser.problem {
                VStack(alignment: .leading, spacing: 8) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold))
                    HStack {
                        Button("Open Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                        }
                        Button("Search again") { browser.restart() }
                    }
                    .buttonStyle(.bordered)
                }
                .padding(14)
                .background(Color.companionAmberText.opacity(0.15), in: RoundedRectangle(cornerRadius: 14))
            } else if browser.hosts.isEmpty {
                Label("Looking for a Jeopardy Host. On the Mac, switch Host on and join the same Wi-Fi.",
                      systemImage: "dot.radiowaves.left.and.right")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            } else {
                VStack(spacing: 8) { ForEach(browser.hosts) { hostRow($0) } }
            }
        }
    }

    private func hostRow(_ host: DiscoveredHost) -> some View {
        let selected = selectedHost?.id == host.id
        return Button {
            selectedHostID = host.id
            focus = .pin
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "desktopcomputer").font(.title2).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.name).font(.headline).lineLimit(1)
                    Text(host.isIncompatible ? "Needs a newer app" : (host.roomCode.map { "Room \($0)" } ?? "No room code"))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.title2).accessibilityHidden(true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Color.companionEmphasis : .clear, lineWidth: 3))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(host.name), room \(host.roomCode ?? "unknown")")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var pinSection: some View {
        let failure = store.joinFailure?.isPINProblem == true ? store.joinFailure : nil
        return VStack(alignment: .leading, spacing: 8) {
            Text("PIN").font(.headline)
            TextField("4 digits, shown on the Mac", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .font(.title2.weight(.bold).monospacedDigit())
                .focused($focus, equals: .pin)
                .onChange(of: pin) { _, new in
                    let digits = String(new.filter(\.isNumber).prefix(4))
                    if digits != new { pin = digits }
                    if failure != nil { store.clearJoinFailure() }
                }
                .padding(14)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(failure == nil ? .clear : Color.companionIncorrect, lineWidth: 3))
            if let failure {
                Label(failure.message, systemImage: "exclamationmark.triangle.fill")
                    .font(.subheadline.weight(.semibold))
                    .labelStyle(StatusLabelStyle(tint: .companionIncorrect))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { focus = nil }
            }
        }
    }

    private func errorBanner(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline.weight(.semibold))
            .labelStyle(StatusLabelStyle(tint: .companionIncorrect))
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.companionIncorrect.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.companionIncorrect, lineWidth: 2))
            .accessibilityElement(children: .combine)
    }

    private var whatIsMissing: String {
        if trimmedName.isEmpty { return "Enter your name to join." }
        if selectedHost == nil { return browser.hosts.isEmpty ? "Waiting for a game to appear." : "Pick a game above." }
        if selectedHost?.isIncompatible == true { return "This Mac needs a newer version of Jeopardy Companion." }
        if pin.count != 4 { return "Enter the 4-digit PIN from the Mac." }
        return ""
    }
}
