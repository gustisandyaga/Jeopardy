//
//  RootView.swift
//  JeopardyCompanion
//
//  Join screen or room, depending on whether the store has a seat.
//

import SwiftUI

struct RootView: View {
    let store: PlayerSessionStore

    var body: some View {
        Group {
            if store.isInRoom {
                RoomView(store: store)
            } else {
                JoinView(store: store)
            }
        }
        .background(Color(.systemBackground))
    }
}
