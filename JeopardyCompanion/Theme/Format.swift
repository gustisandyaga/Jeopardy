//
//  Format.swift
//  JeopardyCompanion
//
//  Small shared helpers for text the views show.
//

import Foundation
import JeopardyKit

/// `$1,300`, `-$200`.
func dollars(_ amount: Int) -> String {
    let digits = abs(amount).formatted(.number)
    return amount < 0 ? "-$\(digits)" : "$\(digits)"
}

/// `+$400`, `-$200`, `$0`. The sign is part of the text, so it doesn't rely on colour.
func signedDollars(_ amount: Int) -> String {
    amount > 0 ? "+\(dollars(amount))" : dollars(amount)
}

/// 1 -> "1st", 2 -> "2nd".
func ordinal(_ n: Int) -> String {
    let suffix: String
    switch (n % 100, n % 10) {
    case (11...13, _): suffix = "th"
    case (_, 1): suffix = "st"
    case (_, 2): suffix = "nd"
    case (_, 3): suffix = "rd"
    default: suffix = "th"
    }
    return "\(n)\(suffix)"
}

/// A, B, C, D…
func choiceLetter(_ index: Int) -> String {
    guard let scalar = UnicodeScalar(65 + index) else { return "?" }
    return String(Character(scalar))
}

extension Array where Element == PlayerState {
    /// Highest score first; ties by name so the order is stable.
    var rankedByScore: [PlayerState] {
        sorted { ($0.score, $1.name) > ($1.score, $0.name) }
    }
}
