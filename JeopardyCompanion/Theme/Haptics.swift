//
//  Haptics.swift
//  JeopardyCompanion
//
//  Touch feedback for the buzzer, via `UIImpactFeedbackGenerator`. Haptics are
//  the one channel that works when the player is looking at the Host's screen,
//  not the phone, so every meaningful buzzer change has a distinct pattern:
//
//    buzz sent     one heavy hit
//    too early     one soft tap (a "no")
//    you're up     three firm hits, 90 ms apart (can't be missed in a pocket or a hand)
//    locked out    two medium hits
//    ready         one light tick
//
//  They are NOT turned off by Reduce Motion (they are not motion), but the
//  system's own Haptics setting still applies.
//

import UIKit

@MainActor
enum Haptics {
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let light = UIImpactFeedbackGenerator(style: .light)

    /// Call when the buzzer appears so the first buzz has no spin-up delay.
    static func prepare() {
        heavy.prepare(); soft.prepare()
    }

    static func buzzSent() { heavy.impactOccurred(intensity: 1) }
    static func tooEarly() { soft.impactOccurred(intensity: 0.8) }
    static func ready() { light.impactOccurred(intensity: 0.7) }

    static func youreUp() {
        Task { @MainActor in
            for _ in 0..<3 {
                heavy.impactOccurred(intensity: 1)
                try? await Task.sleep(for: .milliseconds(90))
            }
        }
    }

    static func lockedOut() {
        Task { @MainActor in
            medium.impactOccurred(intensity: 1)
            try? await Task.sleep(for: .milliseconds(110))
            medium.impactOccurred(intensity: 1)
        }
    }

    /// Light confirmation for a choice, a wager or an answer.
    static func confirm() { medium.impactOccurred(intensity: 0.7) }
}
