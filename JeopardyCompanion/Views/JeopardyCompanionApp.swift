//
//  JeopardyCompanionApp.swift
//  JeopardyCompanion
//
//  Entry point. Owns the one `PlayerSessionStore`.
//
//  Screen stays on while you are in a room (and the app is active): a phone
//  that locks mid-round drops its socket and the player misses a buzz. The
//  idle timer is turned back on the moment you leave or the app goes to the
//  background, so the app never keeps a pocketed phone awake.
//

import SwiftUI
import UIKit

@main
struct JeopardyCompanionApp: App {
    @State private var store = PlayerSessionStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView(store: store)
                .onAppear { updateIdleTimer() }
                .onChange(of: store.isInRoom) { _, _ in updateIdleTimer() }
                .onChange(of: scenePhase) { _, phase in
                    updateIdleTimer()
                    if phase == .active { store.appBecameActive() }
                }
        }
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = store.isInRoom && scenePhase == .active
    }
}
