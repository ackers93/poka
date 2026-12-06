import Foundation

enum MarkdownCodec {
    static func parse(_ markdown: String) -> [Block] {
        parse(lines: markdown.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline))
    }

    private static func parse(lines: [Substring]) -> [Block] {
        var blocks: [Block] = []
        var index = lines.startIndex

        while index < lines.endIndex {
            let line = String(lines[index])
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed == "<!-- poka:columns -->", let layout = parseColumns(lines, start: index + 1) {
                blocks.append(layout.block)
                index = layout.end
                continue
            }

            if let header = cells(in: trimmed), index + 1 < lines.count,
               isTableSeparator(lines[index + 1], width: header.count) {
                var rows = [header]
                index += 2
                while index < lines.count, let row = cells(in: String(lines[index])), row.count == header.count {
                    if index + 1 < lines.count, isTableSeparator(lines[index + 1], width: row.count) { break }
                    rows.append(row)
                    index += 1
                }
                var table = Block(kind: .table)
                table.tableRows = rows
                blocks.append(table)
                continue
            }

            if trimmed == "<details>" {
                index = lines.index(after: index)
                var title = "Toggle"
                if index < lines.endIndex {
                    let summary = String(lines[index]).trimmingCharacters(in: .whitespaces)
                    if summary.hasPrefix("<summary>"), summary.hasSuffix("</summary>") {
                        title = String(summary.dropFirst("<summary>".count).dropLast("</summary>".count))
                        index = lines.index(after: index)
                    }
                }
                var childLines: [Substring] = []
                var depth = 1
                while index < lines.endIndex {
                    let candidate = String(lines[index]).trimmingCharacters(in: .whitespaces)
                    if candidate == "<details>" { depth += 1 }
                    if candidate == "</details>" {
                        depth -= 1
                        if depth == 0 {
                            index = lines.index(after: index)
                            break
                        }
                    }
                    childLines.append(lines[index])
                    index = lines.index(after: index)
                }
                let children = childLines.isEmpty ? [] : parse(lines: childLines)
                blocks.append(Block(kind: .toggle, text: title, children: children))
                continue
            }

            if trimmed.hasPrefix("```") {
                let fenceStart = index
                var body: [String] = []
                index = lines.index(after: index)
                while index < lines.endIndex {
                    let inner = String(lines[index])
                    if inner.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        index = lines.index(after: index)
                        break
                    }
                    body.append(inner)
                    index = lines.index(after: index)
                }
                if trimmed == "```poka-kanban" {
                    if let board = try? JSONDecoder().decode(KanbanBoard.self, from: Data(body.joined(separator: "\n").utf8)),
                       !board.columns.isEmpty,
                       Set(board.columns.map(\.id)).count == board.columns.count,
                       Set(board.cards.map(\.id)).count == board.cards.count,
                       Set(board.cards.map(\.columnID)).isSubset(of: Set(board.columns.map(\.id))) {
                        var block = Block(kind: .kanban)
                        block.kanban = board
                        blocks.append(block)
                    } else {
                        blocks.append(Block(text: lines[fenceStart..<index].joined(separator: "\n")))
                    }
                    continue
                }
                blocks.append(Block(kind: .code, text: body.joined(separator: "\n")))
                continue
            }

            if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                blocks.append(Block(kind: .divider))
                index = lines.index(after: index)
                continue
            }

            if trimmed.isEmpty {
                if blocks.last?.kind == .paragraph, blocks.last?.text.isEmpty == true {
                    index = lines.index(after: index)
                    continue
                }
                blocks.append(Block(kind: .paragraph, text: ""))
                index = lines.index(after: index)
                continue
            }

            if quoteLine(line) != nil {
                var quoted: [String] = []
                while index < lines.endIndex, let content = quoteLine(String(lines[index])) {
                    quoted.append(content)
                    index += 1
                }
                blocks.append(Block(kind: .quote, text: quoted.joined(separator: "\n")))
                continue
            }

            if let link = pageLink(in: trimmed) {
                blocks.append(link)
            } else if trimmed.hasPrefix("### ") {
                blocks.append(Block(kind: .heading3, text: String(trimmed.dropFirst(4))))
            } else if trimmed.hasPrefix("## ") {
                blocks.append(Block(kind: .heading2, text: String(trimmed.dropFirst(3))))
            } else if trimmed.hasPrefix("# ") {
                blocks.append(Block(kind: .heading1, text: String(trimmed.dropFirst(2))))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") {
                blocks.append(Block(kind: .bullet, text: String(trimmed.dropFirst(2))))
            } else if let dot = trimmed.firstIndex(of: "."),
                      dot < trimmed.index(trimmed.startIndex, offsetBy: 4),
                      trimmed[..<dot].allSatisfy(\.isNumber),
                      trimmed.index(after: dot) < trimmed.endIndex,
                      trimmed[trimmed.index(after: dot)] == " "
            {
                let after = trimmed.index(trimmed.index(after: dot), offsetBy: 1, limitedBy: trimmed.endIndex) ?? trimmed.endIndex
                blocks.append(Block(kind: .numbered, text: String(trimmed[after...])))
            } else {
                blocks.append(Block(kind: .paragraph, text: trimmed))
            }
            index = lines.index(after: index)
        }

        if blocks.isEmpty {
            blocks.append(Block())
        }
        return blocks
    }

    private static func parseColumns(_ lines: [Substring], start: Int) -> (block: Block, end: Int)? {
        var columns: [Block] = []
        var index = start
        let prefix = "<!-- poka:column "
        while index < lines.count, lines[index].hasPrefix(prefix), lines[index].hasSuffix(" -->") {
            guard let width = Double(lines[index].dropFirst(prefix.count).dropLast(4)),
                  width.isFinite, width > 0, width <= 1 else { return nil }
            index += 1
            var body: [Substring] = []
            while index < lines.count, lines[index].hasPrefix("    ") {
                body.append(lines[index].dropFirst(4))
                index += 1
            }
            columns.append(.column(width: width, blocks: parse(lines: body)))
        }
        guard columns.count >= 2, index < lines.count, lines[index] == "<!-- /poka:columns -->",
              abs(columns.reduce(0) { $0 + ($1.columnWidth ?? 0) } - 1) < 0.000001 else { return nil }
        return (Block(kind: .columns, children: columns), index + 1)
    }

    private static func quoteLine(_ line: String) -> String? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.first == ">" else { return nil }
        let content = trimmed.dropFirst()
        return String(content.first == " " ? content.dropFirst() : content)
    }

    private static func isTableSeparator(_ line: Substring, width: Int) -> Bool {
        guard let parts = cells(in: String(line)), parts.count == width else { return false }
        return !line.contains("&") && parts.allSatisfy { $0.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil }
    }

    private static func cells(in line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 2, trimmed.first == "|", trimmed.last == "|" else { return nil }
        return String(trimmed.dropFirst().dropLast()).components(separatedBy: "|").map {
            $0.trimmingCharacters(in: .whitespaces)
                .replacingOccurrences(of: "&#124;", with: "|")
                .replacingOccurrences(of: "&#45;", with: "-")
                .replacingOccurrences(of: "&#32;", with: " ")
                .replacingOccurrences(of: "&#10;", with: "\n")
                .replacingOccurrences(of: "&amp;", with: "&")
        }
    }

    private static func pageLink(in line: String) -> Block? {
        var link = line[...]
        var pageID: UUID?
        if let marker = line.range(of: "]] <!-- poka:page "), line.hasSuffix(" -->") {
            let identifier = String(line[marker.upperBound...].dropLast(" -->".count))
            guard let id = UUID(uuidString: identifier) else { return nil }
            pageID = id
            link = line[..<line.index(marker.lowerBound, offsetBy: 2)]
        }

        guard link.hasPrefix("[["), link.hasSuffix("]]"), link.count >= 4 else { return nil }
        let encodedPath = link.dropFirst(2).dropLast(2)
        guard !encodedPath.contains(where: { $0 == "[" || $0 == "]" }),
              let path = encodedPath.removingPercentEncoding,
              path.isEmpty || path.lowercased().hasSuffix(".md") else { return nil }
        var block = Block(kind: .pageLink, text: path)
        block.linkedPageID = pageID
        return block
    }

    static func serialize(_ blocks: [Block]) -> String {
        var lines: [String] = []
        for block in blocks {
            switch block.kind {
            case .kanban:
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                let board = block.kanban ?? KanbanBoard(title: block.text)
                if let data = try? encoder.encode(board) {
                    // Keep Unicode line separators inside JSON strings from becoming Markdown lines.
                    let json = String(decoding: data, as: UTF8.self)
                        .replacingOccurrences(of: "\u{0085}", with: "\\u0085")
                        .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
                        .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
                    lines += ["```poka-kanban", json, "```"]
                }
            case .columns:
                lines.append("<!-- poka:columns -->")
                for column in block.children {
                    lines.append("<!-- poka:column \(column.columnWidth ?? 1 / Double(block.children.count)) -->")
                    lines += serialize(column.children).components(separatedBy: "\n").map { "    " + $0 }
                }
                lines.append("<!-- /poka:columns -->")
            case .table:
                let rows = block.tableRows ?? Block.newTable(title: block.text)
                for (index, row) in rows.enumerated() {
                    let cells = row.map { cell in
                        var value = cell.replacingOccurrences(of: "&", with: "&amp;")
                            .replacingOccurrences(of: "|", with: "&#124;")
                            .replacingOccurrences(of: "\n", with: "&#10;")
                        if value.hasPrefix(" ") || value.hasSuffix(" ") {
                            value = value.replacingOccurrences(of: " ", with: "&#32;")
                        }
                        if value.range(of: "^:?-{3,}:?$", options: .regularExpression) != nil {
                            value = value.replacingOccurrences(of: "-", with: "&#45;")
                        }
                        return value
                    }
                    lines.append("| " + cells.joined(separator: " | ") + " |")
                    if index == 0 {
                        lines.append("| " + Array(repeating: "---", count: row.count).joined(separator: " | ") + " |")
                    }
                }
            case .pageLink:
                let allowed = CharacterSet(charactersIn: "%[]").union(.newlines).inverted
                let path = block.text.addingPercentEncoding(withAllowedCharacters: allowed) ?? block.text
                let identifier = block.linkedPageID.map { " <!-- poka:page \($0.uuidString) -->" } ?? ""
                lines.append("[[\(path)]]\(identifier)")
            case .paragraph:
                lines.append(block.text)
            case .heading1:
                lines.append("# \(block.text)")
            case .heading2:
                lines.append("## \(block.text)")
            case .heading3:
                lines.append("### \(block.text)")
            case .bullet:
                lines.append("- \(block.text)")
            case .numbered:
                lines.append("1. \(block.text)")
            case .quote:
                lines += block.text.components(separatedBy: .newlines).map { $0.isEmpty ? ">" : "> " + $0 }
            case .code:
                lines.append("```")
                if !block.text.isEmpty {
                    lines.append(block.text)
                }
                lines.append("```")
            case .divider:
                lines.append("---")
            case .toggle:
                lines.append("<details>")
                lines.append("<summary>\(block.text)</summary>")
                if !block.children.isEmpty {
                    lines.append(serialize(block.children))
                }
                lines.append("</details>")
            }
        }
        return lines.joined(separator: "\n")
    }
}
