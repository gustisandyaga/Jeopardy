//
//  Category.swift
//  Jeopardy
//
//  A board column: its title, its "how to play" rules text, and its position
//  on the board. Replaces the old string-keyed `CategoryInfo` sidecar plus the
//  plain `String` on `Clue` — renaming a category is now one assignment
//  (`category.title = …`) instead of a sweep over every clue that used the
//  name, and a clue can no longer drift out of sync with its category's rules.
//
//  Deleting a Category cascades to its clues. The UI never deletes a category
//  that still has clues (see `CategoryStore.removeEmptyCategories`), so the
//  cascade is a safety net, not a feature the Host reaches for.
//

import Foundation
import SwiftData

@Model
final class Category {
    @Attribute(.unique) var id: UUID
    var title: String
    var rulesText: String
    /// Left-to-right column position. New categories append (max + 1);
    /// board import preserves file order.
    var displayOrder: Int

    @Relationship(deleteRule: .cascade, inverse: \Clue.category)
    var clues: [Clue] = []

    init(id: UUID = UUID(), title: String, rulesText: String = "", displayOrder: Int = 0) {
        self.id = id
        self.title = title
        self.rulesText = rulesText
        self.displayOrder = displayOrder
    }
}
