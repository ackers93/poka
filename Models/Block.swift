import Foundation

enum BlockKind: String, CaseIterable, Identifiable, Codable {
    case paragraph
    case heading1
    case heading2
    case heading3
    case bullet
    case numbered
    case quote
    case code
    case divider
    case toggle
    case table
    case pageLink
    case columns
    case kanban

    var id: String { rawValue }

    var menuTitle: String {
        switch self {
        case .columns: "Columns"
        case .kanban: "Kanban Board"
        case .pageLink: "Link to page"
        case .paragraph: "Text"
        case .heading1: "Heading 1"
        case .heading2: "Heading 2"
        case .heading3: "Heading 3"
        case .bullet: "Bulleted list"
        case .numbered: "Numbered list"
        case .quote: "Quote"
        case .code: "Code"
        case .divider: "Divider"
        case .table: "Table"
        case .toggle: "Toggle"
        }
    }

    var menuKeywords: [String] {
        switch self {
        case .columns: ["columns", "split", "layout"]
        case .kanban: ["kanban", "board", "workflow"]
        case .pageLink: ["link", "page"]
        case .paragraph: ["text", "paragraph", "p"]
        case .heading1: ["h1", "heading1", "heading", "title"]
        case .heading2: ["h2", "heading2"]
        case .heading3: ["h3", "heading3"]
        case .bullet: ["bullet", "ul", "list"]
        case .numbered: ["numbered", "ol", "1"]
        case .quote: ["quote", "blockquote"]
        case .code: ["code", "snippet"]
        case .divider: ["divider", "line", "hr", "---"]
        case .table: ["table", "grid"]
        case .toggle: ["toggle", "dropdown", "details", "collapse", "nested"]
        }
    }

    var systemImage: String {
        switch self {
        case .columns: "rectangle.split.2x1"
        case .kanban: "rectangle.split.3x1"
        case .pageLink: "link"
        case .paragraph: "text.alignleft"
        case .heading1: "textformat.size.larger"
        case .heading2: "textformat.size"
        case .heading3: "textformat.size.smaller"
        case .bullet: "list.bullet"
        case .numbered: "list.number"
        case .quote: "text.quote"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .divider: "minus"
        case .table: "tablecells"
        case .toggle: "chevron.right"
        }
    }
}

struct Block: Identifiable, Equatable, Codable {
    let id: UUID
    var kind: BlockKind
    var text: String
    var linkedPageID: UUID?
    var tableRows: [[String]]?
    var kanban: KanbanBoard?
    var children: [Block]
    // Column containers live in a columns block's children so ordinary tree edits work inside them.
    var columnWidth: Double?

    static func column(width: Double, blocks: [Block]) -> Block {
        var column = Block(children: blocks)
        column.columnWidth = width
        return column
    }

    mutating func addColumn() {
        children.append(.column(width: 1, blocks: [Block()]))
        let width = 1 / Double(children.count)
        for index in children.indices { children[index].columnWidth = width }
    }

    static func newTable(title: String) -> [[String]] {
        [[title.isEmpty ? "Column 1" : title, "Column 2"], ["", ""]]
    }

    init(id: UUID = UUID(), kind: BlockKind = .paragraph, text: String = "", children: [Block] = []) {
        self.id = id
        self.kind = kind
        self.text = text
        self.tableRows = kind == .table ? Self.newTable(title: text) : nil
        self.kanban = kind == .kanban ? KanbanBoard(title: text) : nil
        self.children = children
    }
}

struct SlashCommandState: Equatable {
    var filter: String
    /// Number of characters to remove from the end of `text` (includes `/` and filter).
    var suffixLength: Int
}

struct ReusableBlock: Identifiable, Codable {
    let id: UUID
    let name: String
    let blocks: [Block]

    init(name: String, blocks: [Block]) {
        self.id = UUID()
        self.name = name
        self.blocks = blocks
    }
}

enum SlashCommandParser {
    /// Notion-style: `/` at the end of the block text opens the menu; characters after `/` filter it.
    static func activeCommand(in text: String) -> SlashCommandState? {
        guard let slashIndex = text.lastIndex(of: "/") else { return nil }
        let afterSlash = text[text.index(after: slashIndex)...]
        if afterSlash.contains("\n") { return nil }
        let filter = String(afterSlash)
        if filter.contains(" ") { return nil }
        let suffixLength = text.distance(from: slashIndex, to: text.endIndex)
        return SlashCommandState(filter: filter, suffixLength: suffixLength)
    }
}
