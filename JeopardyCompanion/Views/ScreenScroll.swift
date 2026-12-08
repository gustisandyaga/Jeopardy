//
//  ScreenScroll.swift
//  JeopardyCompanion
//
//  A vertical `ScrollView`, except when `rendersStatically` is set. SwiftUI's
//  `ImageRenderer` (the only way to look at these screens without Screen
//  Recording permission, see CLAUDE.md) draws nothing inside a `ScrollView`, so a
//  throwaway render harness turns this on to lay the content out in place.
//  Production never sets it.
//

import SwiftUI

private struct RendersStaticallyKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var rendersStatically: Bool {
        get { self[RendersStaticallyKey.self] }
        set { self[RendersStaticallyKey.self] = newValue }
    }
}

struct ScreenScroll<Content: View>: View {
    @Environment(\.rendersStatically) private var rendersStatically
    @ViewBuilder var content: Content

    var body: some View {
        if rendersStatically {
            VStack(spacing: 0) { content; Spacer(minLength: 0) }
        } else {
            ScrollView { content }
        }
    }
}
