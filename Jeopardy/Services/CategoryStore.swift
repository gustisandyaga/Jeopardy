//
//  CategoryStore.swift
//  Jeopardy
//
//  The few places where a category has to be found, created or cleaned up.
//  The editor works on a plain title string (ClueDraft never holds SwiftData
//  objects), so Save resolves that title to a Category here.
//

import Foundation
import SwiftData

enum CategoryStore {

    /// Trimmed, case-insensitive match, so "history" and "History " land in
    /// the same column instead of silently creating a twin.
    static func find(title: String, in context: ModelContext, excluding other: Category? = nil) -> Category? {
        let wanted = normalized(title)
        guard !wanted.isEmpty else { return nil }
        let all = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        return all.first { $0 !== other && normalized($0.title) == wanted }
    }

    /// The existing category for `title`, or a new one appended after the last column.
    static func resolve(title: String, in context: ModelContext) -> Category {
        if let existing = find(title: title, in: context) { return existing }
        let all = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        let category = Category(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            displayOrder: (all.map(\.displayOrder).max() ?? -1) + 1
        )
        context.insert(category)
        return category
    }

    /// Removes categories with no clues left (last clue deleted or moved to
    /// another category), so the board never shows an empty column header.
    static func removeEmptyCategories(in context: ModelContext) {
        let all = (try? context.fetch(FetchDescriptor<Category>())) ?? []
        for category in all where !category.clues.contains(where: { !$0.isDeleted }) {
            context.delete(category)
        }
    }

    private static func normalized(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
