//
//  LocalBonjourHostBrowser.swift
//  JeopardyCompanion
//
//  Finds Jeopardy Hosts on the local network: an `NWBrowser` for
//  `_jeopardy-host._tcp`, publishing the live list as `hosts`. The room code
//  comes from the service's TXT record (`roomCode`, `protocolVersion`), which
//  the Host publishes; the PIN is never in it.
//
//  Needs `NSBonjourServices` and `NSLocalNetworkUsageDescription` in the
//  Info.plist (see Config/JeopardyCompanion-Info.plist). If the person says no to
//  the Local Network prompt the browser never leaves `.waiting`; that is
//  surfaced as `problem` so the Join screen can say what to do.
//

import Foundation
import Network
import Observation
import JeopardyKit

struct DiscoveredHost: Identifiable, Equatable, Sendable {
    /// Bonjour service name + type + domain: stable while the service is up.
    let id: String
    /// The Host Mac's name, as advertised.
    let name: String
    /// nil if the TXT record is missing (a Host that isn't ours).
    let roomCode: String?
    let protocolVersion: Int?
    let endpoint: NWEndpoint

    /// Newer than this app understands.
    var isIncompatible: Bool { (protocolVersion ?? WireProtocol.currentVersion) > WireProtocol.currentVersion }
}

@MainActor
@Observable
final class LocalBonjourHostBrowser {

    static let serviceType = "_jeopardy-host._tcp"

    private(set) var hosts: [DiscoveredHost] = []
    private(set) var isSearching = false
    /// A person-readable reason the search can't work (usually Local Network is off).
    private(set) var problem: String?

    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(
            for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil),
            using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated { self?.stateChanged(state) }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(from: results) }
        }
        self.browser = browser
        isSearching = true
        problem = nil
        browser.start(queue: .main)
    }

    func stop() {
        browser?.stateUpdateHandler = nil
        browser?.browseResultsChangedHandler = nil
        browser?.cancel()
        browser = nil
        isSearching = false
    }

    /// Start over (e.g. after the person changed a setting).
    func restart() {
        stop()
        hosts = []
        start()
    }

    // MARK: - Callbacks

    private func stateChanged(_ state: NWBrowser.State) {
        switch state {
        case .ready:
            problem = nil
        case .waiting(let error), .failed(let error):
            // Waiting with a DNS policy error is what a denied Local Network prompt looks like.
            if case .dns = error {
                problem = "Local Network access is off. Turn it on for this app in Settings ▸ Privacy & Security ▸ Local Network, then come back."
            } else {
                problem = "Can't search for games: \(error.localizedDescription)"
            }
            if case .failed = state { isSearching = false }
        default:
            break
        }
    }

    private func update(from results: Set<NWBrowser.Result>) {
        hosts = results.compactMap { result -> DiscoveredHost? in
            guard case let .service(name, type, domain, _) = result.endpoint else { return nil }
            var roomCode: String?
            var version: Int?
            if case .bonjour(let txt) = result.metadata {
                roomCode = txt["roomCode"]
                version = txt["protocolVersion"].flatMap(Int.init)
            }
            return DiscoveredHost(
                id: "\(name).\(type)\(domain)", name: name,
                roomCode: roomCode, protocolVersion: version, endpoint: result.endpoint)
        }
        .sorted { ($0.name, $0.id) < ($1.name, $1.id) }
    }
}
