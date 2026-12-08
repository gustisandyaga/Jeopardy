//
//  ImageZoomView.swift
//  JeopardyCompanion
//
//  Full-screen viewer for a clue's image: pinch to zoom (1x to 6x), drag to pan, double-tap
//  to toggle 1x / 2.5x, Close button to leave. The clue card shows the image at most 180 pt
//  tall, which is too small for a map or a diagram, so this is how a player reads the detail.
//
//  Design notes
//   - User control (Nielsen #3): a visible Close button (44 pt, top of the screen, Fitts's Law),
//     plus the VoiceOver escape gesture; the image never traps you.
//   - Recognition over recall (#6): the gestures are not the only way in or out, and the clue card
//     says "Tap to zoom" in words on the image.
//   - WCAG 2.5.1 (pointer gestures): double-tap and the Close button are single-pointer
//     alternatives to the pinch; VoiceOver users get "Zoom in / Zoom out" custom actions.
//   - Reduce Motion: the double-tap zoom jumps instead of animating.
//   - Close: white on black.opacity(0.65) over the black screen is 21:1 (the button sits on black).
//

import SwiftUI
import UIKit

struct ImageZoomView: View {
    let image: UIImage
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let maxScale: CGFloat = 6
    static let doubleTapScale: CGFloat = 2.5

    @State private var scale: CGFloat = 1
    @State private var committedScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var committedOffset: CGSize = .zero

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()

                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: geo.size.width, height: geo.size.height)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnify(in: geo.size).simultaneously(with: pan(in: geo.size)))
                    .onTapGesture(count: 2) { toggleZoom(in: geo.size) }
                    .accessibilityLabel("Clue image")
                    .accessibilityHint("Pinch to zoom, drag to move. Double tap to zoom in or out.")
                    .accessibilityAddTraits(.isImage)
                    .accessibilityAction(named: "Zoom in") { setScale(min(scale * 2, Self.maxScale), in: geo.size) }
                    .accessibilityAction(named: "Zoom out") { setScale(max(scale / 2, 1), in: geo.size) }

                Button { dismiss() } label: {
                    Label("Close", systemImage: "xmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(.black.opacity(0.65), in: Capsule())
                        .overlay(Capsule().strokeBorder(.white.opacity(0.8), lineWidth: 1.5))
                }
                .padding(.top, 8).padding(.trailing, 16)
            }
        }
        .accessibilityAction(.escape) { dismiss() }
        .statusBarHidden()
    }

    // MARK: Gestures

    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                scale = min(max(committedScale * value.magnification, 1), Self.maxScale)
            }
            .onEnded { _ in
                committedScale = scale
                settleOffset(in: size)
            }
    }

    private func pan(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = clamped(CGSize(width: committedOffset.width + value.translation.width,
                                        height: committedOffset.height + value.translation.height), in: size)
            }
            .onEnded { _ in
                committedOffset = offset
            }
    }

    // MARK: Helpers

    /// You can't pan past the image's edge: at scale s the image overhangs by (s - 1) / 2 of its size per side.
    private func clamped(_ value: CGSize, in size: CGSize) -> CGSize {
        let maxX = size.width * (scale - 1) / 2
        let maxY = size.height * (scale - 1) / 2
        return CGSize(width: min(max(value.width, -maxX), maxX), height: min(max(value.height, -maxY), maxY))
    }

    private func settleOffset(in size: CGSize) {
        offset = scale <= 1 ? .zero : clamped(offset, in: size)
        committedOffset = offset
    }

    private func setScale(_ new: CGFloat, in size: CGSize) {
        let apply = {
            scale = new
            committedScale = new
            settleOffset(in: size)
        }
        if reduceMotion { apply() } else { withAnimation(.easeOut(duration: 0.2), apply) }
    }

    private func toggleZoom(in size: CGSize) {
        setScale(scale > 1 ? 1 : Self.doubleTapScale, in: size)
    }
}
