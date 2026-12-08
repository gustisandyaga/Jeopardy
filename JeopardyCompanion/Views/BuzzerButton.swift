//
//  BuzzerButton.swift
//  JeopardyCompanion
//
//  The five-state buzzer. Each state is told apart by FIVE independent cues so
//  no one has to rely on colour (WCAG 1.4.1): fill luminance, symbol, word,
//  border treatment, and haptic pattern (see `Haptics`). Definitions and
//  contrast numbers are in `BuzzerStyle` / CompanionColors.swift.
//
//  It reacts on TOUCH-DOWN, not on finger-lift: on a buzzer, tens of
//  milliseconds are the game. VoiceOver users get the same action through the
//  accessibility default action, since they can't "touch down" by itself.
//
//  Reduce Motion: the "you're up" ring stops pulsing and stays a static, thicker
//  ring. Nothing else on this button moves.
//

import SwiftUI
import JeopardyKit

struct BuzzerButton: View {
    let state: PlayerBuzzerState
    /// True for a moment after a premature press: the label says why nothing happened.
    let showsTooEarly: Bool
    let onPress: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPressed = false
    @State private var pulse = false
    @ScaledMetric(relativeTo: .largeTitle) private var symbolSize: CGFloat = 64

    private var style: BuzzerStyle { BuzzerStyle(state) }
    private var isTooEarlyShown: Bool { showsTooEarly && state == .disabled }
    private let corner: CGFloat = 32

    var body: some View {
        let style = self.style
        ZStack {
            shape.fill(style.fill)
            border(style)

            VStack(spacing: 14) {
                Image(systemName: isTooEarlyShown ? "hand.raised.fill" : style.symbol)
                    .font(.system(size: symbolSize, weight: .bold))
                    .accessibilityHidden(true)
                Text(isTooEarlyShown ? "TOO EARLY" : style.title)
                    .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
                    .padding(.horizontal, 12)
            }
            .foregroundStyle(style.foreground)

            // Pressed feedback is a tint, not a scale (Reduce Motion: no scaling).
            if isPressed { shape.fill(style.foreground.opacity(0.18)) }
        }
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
        .contentShape(shape)
        .onLongPressGesture(minimumDuration: 0, maximumDistance: 60, perform: {}, onPressingChanged: { pressing in
            if pressing && !isPressed { onPress() }
            isPressed = pressing
        })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isTooEarlyShown ? "Too early. Wait for the Host." : style.spokenLabel)
        .accessibilityHint(style.spokenHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default) { onPress() }
        .onAppear { startPulseIfNeeded() }
        .onChange(of: state) { _, _ in startPulseIfNeeded() }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: corner, style: .continuous) }

    @ViewBuilder
    private func border(_ style: BuzzerStyle) -> some View {
        switch style.border {
        case .dashed:
            shape.inset(by: 4).stroke(style.borderColor, style: StrokeStyle(lineWidth: 5, dash: [14, 10]))
        case .solid:
            shape.inset(by: 4).stroke(style.borderColor, lineWidth: 6)
        case .outline:
            // Queued: an amber outline on a dark fill, so it reads as "waiting", not "go".
            shape.inset(by: 4).stroke(style.borderColor, lineWidth: 8)
        case .double:
            ZStack {
                shape.inset(by: 4).stroke(style.borderColor, lineWidth: 4)
                shape.inset(by: 16).stroke(style.borderColor, lineWidth: 2)
            }
        case .ring:
            ZStack {
                shape.inset(by: 4).stroke(style.borderColor, lineWidth: 6)
                // Pulsing halo; static and thicker under Reduce Motion.
                shape.inset(by: reduceMotion ? 12 : (pulse ? 10 : 24))
                    .stroke(style.borderColor.opacity(reduceMotion ? 0.9 : (pulse ? 0.9 : 0.25)),
                            lineWidth: reduceMotion ? 6 : 4)
            }
        }
    }

    private func startPulseIfNeeded() {
        guard case .active = state, !reduceMotion else { pulse = false; return }
        pulse = false
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { pulse = true }
    }
}
