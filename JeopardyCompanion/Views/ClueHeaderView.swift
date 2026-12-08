//
//  ClueHeaderView.swift
//  JeopardyCompanion
//
//  The clue as the phone may show it: category, value (or a Daily Double /
//  Final Jeopardy badge), the question, and what the Host is playing that the
//  phone can't (video or audio). Raw media never crosses the wire, so those
//  get a badge, not a player. An image arrives as a small JPEG still.
//
//  Tapping the image opens it full screen with pinch-to-zoom (`ImageZoomView`).
//
//  Navy card with white text (16:1), like the Host's board, so a clue always
//  looks like a clue (Gestalt: similarity across the two apps).
//

import SwiftUI
import UIKit
import JeopardyKit

struct ClueHeaderView: View {
    let clue: CluePromptDTO
    let isDailyDouble: Bool

    @State private var showsZoom = false

    private var isFinal: Bool {
        clue.interactionMode == .finalJeopardyWager || clue.interactionMode == .finalJeopardyAnswer
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(clue.categoryTitle.uppercased())
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(Color.companionOnNavySecondary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if isFinal {
                    badge("Final Jeopardy", symbol: "star.circle.fill")
                } else if isDailyDouble {
                    badge("Daily Double", symbol: "2.circle.fill")
                } else if clue.pointValue > 0 {
                    Text(dollars(clue.pointValue))
                        .font(.title3.weight(.heavy).monospacedDigit())
                        .foregroundStyle(Color.companionSaffron)
                }
            }

            if !clue.question.isEmpty {
                Text(clue.question)
                    .font(.system(.title3, design: .serif).weight(.bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let data = clue.imageThumbnailData, let image = UIImage(data: data) {
                // A visible, labelled control, not a hidden gesture (Nielsen #6): the caption is
                // white on black at 65% over the image, at least 7:1 even on a white picture.
                Button { showsZoom = true } label: {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxHeight: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .bottomTrailing) {
                            Label("Tap to zoom", systemImage: "arrow.up.left.and.arrow.down.right")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(.black.opacity(0.65), in: Capsule())
                                .padding(8)
                        }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clue image")
                .accessibilityHint("Opens the image full screen so you can zoom in.")
                .fullScreenCover(isPresented: $showsZoom) { ImageZoomView(image: image) }
            }

            if clue.hasVideo || clue.hasAudio {
                VStack(alignment: .leading, spacing: 8) {
                    if clue.hasVideo { mediaBadge("Watch Video on Host Screen", symbol: "play.rectangle.fill") }
                    if clue.hasAudio { mediaBadge("Listen to Host Audio", symbol: "speaker.wave.2.fill") }
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.companionNavy, in: RoundedRectangle(cornerRadius: 20))
        .accessibilityElement(children: .contain)
    }

    private func badge(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.heavy))
            .lineLimit(1).fixedSize()
            .foregroundStyle(Color.companionDailyDouble)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .overlay(Capsule().stroke(Color.companionDailyDouble, lineWidth: 1.5))
    }

    private func mediaBadge(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.companionNavyRaised, in: Capsule())
    }
}
