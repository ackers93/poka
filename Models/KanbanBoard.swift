import Foundation

struct KanbanBoard: Codable, Equatable {
    var title: String
    var columns = ["To Do", "In Progress", "Done"].map { KanbanColumn(title: $0) }
    var cards: [KanbanCard] = []
    var sort: Sort = .added

    enum Sort: String, Codable, CaseIterable {
        case added, dateAscending, dateDescending, titleAscending, titleDescending

        var label: String {
            switch self {
            case .added: "Order added"
            case .dateAscending: "Date (oldest first)"
            case .dateDescending: "Date (newest first)"
            case .titleAscending: "Title (A–Z)"
            case .titleDescending: "Title (Z–A)"
            }
        }
    }

    func visibleCards(matching search: String, tag: String?, day: String?) -> [UUID: [KanbanCard]] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = cards.filter { card in
            let matchesTag = tag.map { selected in
                card.tags.contains { $0.localizedCaseInsensitiveCompare(selected) == .orderedSame }
            } ?? true
            return (query.isEmpty || card.title.localizedStandardContains(query)
                || card.description.localizedStandardContains(query)
                || card.tags.contains { $0.localizedStandardContains(query) })
                && matchesTag
                && (day == nil || card.day == day)
        }
        let sorted: [KanbanCard]
        switch sort {
        case .added:
            sorted = matches
        case .dateAscending:
            sorted = matches.sorted { $0.day < $1.day }
        case .dateDescending:
            sorted = matches.sorted { $0.day > $1.day }
        case .titleAscending:
            sorted = matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        case .titleDescending:
            sorted = matches.sorted { $0.title.localizedStandardCompare($1.title) == .orderedDescending }
        }
        return Dictionary(grouping: sorted, by: \.columnID)
    }

    mutating func moveColumn(_ id: UUID, by offset: Int) {
        guard let index = columns.firstIndex(where: { $0.id == id }),
              columns.indices.contains(index + offset) else { return }
        columns.swapAt(index, index + offset)
    }

    mutating func removeColumn(_ id: UUID) {
        guard columns.count > 1, let index = columns.firstIndex(where: { $0.id == id }) else { return }
        let destination = columns[index == 0 ? 1 : index - 1].id
        for cardIndex in cards.indices where cards[cardIndex].columnID == id {
            cards[cardIndex].columnID = destination
        }
        columns.remove(at: index)
    }
}

struct KanbanColumn: Codable, Equatable, Identifiable {
    var id = UUID()
    var title: String
}

struct KanbanCard: Codable, Equatable, Identifiable {
    var id = UUID()
    var columnID: UUID
    var day: String
    var title = ""
    var description = ""
    var tags: [String] = []
}

enum KanbanDate {
    static func day(for date: Date) -> String {
        date.formatted(storageFormat)
    }

    static func date(for day: String) -> Date? {
        try? storageFormat.parse(day)
    }

    static func label(for day: String) -> String {
        date(for: day)?.formatted(date: .abbreviated, time: .omitted) ?? day
    }

    private static var storageFormat: Date.ISO8601FormatStyle {
        Date.ISO8601FormatStyle(timeZone: .current).year().month().day().dateSeparator(.dash)
    }
}
