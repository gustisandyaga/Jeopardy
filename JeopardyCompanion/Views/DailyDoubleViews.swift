//
//  DailyDoubleViews.swift
//  JeopardyCompanion
//
//  How a Daily Double looks on a phone. The Host picks who answers and the wager
//  (nobody wagers on their phone), so each phone is in one of three roles
//  (`PlayerSessionStore.DailyDoubleRole`):
//
//    you      -> a banner with the wager; the buzzer / choices are live ("You're up!").
//    other    -> a locked panel in the buzzer's place: "Daily Double: Ben is answering for $500".
//    waiting  -> the same locked panel: the Host hasn't picked anyone yet.
//
//  Design notes
//   - Visibility of system status (Nielsen #1): a locked phone says WHY it is locked and who
//     has the floor, instead of showing a dead buzzer.
//   - Not colour alone (WCAG 1.4.1): every state is a symbol + words. The locked panel reuses the
//     buzzer's Disabled look (dark fill, dashed border, lock) so "can't act" looks the same
//     everywhere (Nielsen #4 consistency).
//   - Contrast: banner is white / saffron on navy #002147 (16.05 / 8.71, Lc 105 / 66, see
//     CompanionColors); the locked panel is #F2F3F5 on #3F434B (8.94, Lc 89).
//

import SwiftUI
import JeopardyKit

/// The strip above the clue controls. `none` draws nothing.
struct DailyDoubleBanner: View {
    let role: PlayerSessionStore.DailyDoubleRole

    var body: some View {
        switch role {
        case .none:
            EmptyView()
        case .you(let wager):
            banner(symbol: "star.circle.fill", title: "You're up for the Daily Double!",
                   detail: "Your wager: \(dollars(wager))", emphasizeDetail: true)
        case .other(let name, let wager):
            banner(symbol: "lock.fill", title: "Daily Double",
                   detail: "\(name) is answering for \(dollars(wager)).", emphasizeDetail: false)
        case .waitingForHost:
            banner(symbol: "hourglass", title: "Daily Double",
                   detail: "Waiting for the Host to pick who answers.", emphasizeDetail: false)
        }
    }

    private func banner(symbol: String, title: String, detail: String, emphasizeDetail: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.title2.weight(.bold))
                .foregroundStyle(Color.companionSaffron)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.white)
                Text(detail)
                    .font(emphasizeDetail ? .title3.weight(.heavy).monospacedDigit() : .subheadline)
                    .foregroundStyle(emphasizeDetail ? Color.companionSaffron : Color.companionOnNavySecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.companionNavy, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
    }
}

/// Takes the buzzer's place for a player who isn't answering the Daily Double.
struct DailyDoubleLockedPanel: View {
    let role: PlayerSessionStore.DailyDoubleRole

    private var message: String {
        switch role {
        case .other(let name, let wager): return "\(name) is answering for \(dollars(wager))"
        default: return "Waiting for the Host to pick who answers"
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 32, style: .continuous)
        VStack(spacing: 14) {
            Image(systemName: "lock.fill").font(.system(size: 56, weight: .bold)).accessibilityHidden(true)
            Text("DAILY DOUBLE")
                .font(.system(.title, design: .rounded).weight(.heavy))
            Text(message)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)
        }
        .foregroundStyle(Color(hex: "#F2F3F5"))
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: .infinity)
        .background(shape.fill(Color(hex: "#3F434B")))
        .overlay(shape.strokeBorder(Color(hex: "#C5C9D0"), style: StrokeStyle(lineWidth: 4, dash: [14, 10])))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily Double. \(message). Your buzzer is locked.")
    }
}
