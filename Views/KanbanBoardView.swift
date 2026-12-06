import SwiftUI
import UniformTypeIdentifiers

struct KanbanBoardView: View {
    let blockID: UUID
    @Binding var board: KanbanBoard
    @State private var search = ""
    @State private var tag: String?
    @State private var day: String?
    @State private var columnName = ""
    @State private var columnToRename: UUID?
    @State private var isNamingColumn = false
    @State private var columnToRemove: KanbanColumn?
    @State private var cardToEdit: KanbanCard?
    @State private var cardToDelete: KanbanCard?
    @State private var dropColumnID: UUID?

    private var tags: [String] {
        let candidates = [tag].compactMap { $0 } + board.cards.flatMap(\.tags)
        let unique = Dictionary(grouping: candidates, by: { $0.lowercased() })
        return unique.values.compactMap(\.first).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    private var days: [String] {
        Set([day].compactMap { $0 } + board.cards.map(\.day)).sorted(by: >)
    }

    var body: some View {
        let cardsByColumn = board.visibleCards(matching: search, tag: tag, day: day)
        VStack(alignment: .leading, spacing: 12) {
            Text(board.title.isEmpty ? "Kanban Board" : board.title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            ViewThatFits(in: .horizontal) {
                HStack {
                    searchField
                    actions
                }
                VStack(alignment: .leading) {
                    searchField
                    actions
                }
            }

            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(board.columns.enumerated()), id: \.element.id) { index, column in
                        columnView(column, at: index, cards: cardsByColumn[column.id] ?? [])
                    }
                }
                .padding(.bottom, 8)
            }

            if cardsByColumn.isEmpty, !board.cards.isEmpty {
                Text("No cards match the current filters.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
        .alert(columnToRename == nil ? "Add Column" : "Rename Column", isPresented: $isNamingColumn) {
            TextField("Column name", text: $columnName)
            Button(columnToRename == nil ? "Add" : "Rename", action: saveColumnName)
                .disabled(columnName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        }
        .alert("Remove Column?", isPresented: Binding(
            get: { columnToRemove != nil },
            set: { if !$0 { columnToRemove = nil } }
        ), presenting: columnToRemove) { column in
            Button("Remove", role: .destructive) { board.removeColumn(column.id) }
            Button("Cancel", role: .cancel) {}
        } message: { column in
            if let index = board.columns.firstIndex(where: { $0.id == column.id }), board.columns.count > 1 {
                let destination = board.columns[index == 0 ? 1 : index - 1].title
                Text("Cards in “\(column.title)” will move to “\(destination)”.")
            }
        }
        .alert("Delete Card?", isPresented: Binding(
            get: { cardToDelete != nil },
            set: { if !$0 { cardToDelete = nil } }
        ), presenting: cardToDelete) { card in
            Button("Delete", role: .destructive) { board.cards.removeAll { $0.id == card.id } }
            Button("Cancel", role: .cancel) {}
        } message: { card in
            Text("“\(card.title)” will be removed from this board.")
        }
        .sheet(item: $cardToEdit) { card in
            KanbanCardEditor(card: card, columns: board.columns) { updated in
                guard board.columns.contains(where: { $0.id == updated.columnID }) else { return }
                if let index = board.cards.firstIndex(where: { $0.id == updated.id }) {
                    board.cards[index] = updated
                } else {
                    board.cards.append(updated)
                }
            }
        }
    }

    private var searchField: some View {
        TextField("Search cards", text: $search)
            .textFieldStyle(.roundedBorder)
            .frame(minWidth: 136)
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Menu {
                Picker("Sort cards by", selection: $board.sort) {
                    ForEach(KanbanBoard.Sort.allCases, id: \.self) { sort in
                        Text(sort.label).tag(sort)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .help(board.sort.label)

            Menu {
                Picker("Tag", selection: $tag) {
                    Text("All tags").tag(nil as String?)
                    ForEach(tags, id: \.self) { Text($0).tag(Optional($0)) }
                }
                Picker("Date", selection: $day) {
                    Text("All dates").tag(nil as String?)
                    ForEach(days, id: \.self) { Text(KanbanDate.label(for: $0)).tag(Optional($0)) }
                }
                Button("Clear filters") {
                    search = ""
                    tag = nil
                    day = nil
                }
                .disabled(search.isEmpty && tag == nil && day == nil)
            } label: {
                Label(
                    tag == nil && day == nil ? "Filter" : "Filtered",
                    systemImage: tag == nil && day == nil ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
                )
            }
            .help("Filter by tag or date")

            Button {
                nameColumn(nil)
            } label: {
                Label("Add column", systemImage: "plus.rectangle")
                    .labelStyle(.iconOnly)
            }
            .help("Add column")
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func columnView(_ column: KanbanColumn, at index: Int, cards: [KanbanCard]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(column.title)
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(cards.count.formatted())
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("\(cards.count) cards")
                Spacer(minLength: 0)
                Menu {
                    Button("Rename…") { nameColumn(column) }
                    Button("Move left") { board.moveColumn(column.id, by: -1) }
                        .disabled(index == 0)
                    Button("Move right") { board.moveColumn(column.id, by: 1) }
                        .disabled(index + 1 == board.columns.count)
                    Button("Remove Column…", role: .destructive) { columnToRemove = column }
                        .disabled(board.columns.count == 1)
                } label: {
                    Label("Options for \(column.title)", systemImage: "ellipsis")
                        .labelStyle(.iconOnly)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            ForEach(cards) { card in
                cardView(card)
            }

            Button {
                cardToEdit = KanbanCard(columnID: column.id, day: KanbanDate.day(for: .now))
            } label: {
                Label("Add card", systemImage: "plus")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.borderless)
            .padding(.vertical, 4)
            .accessibilityLabel("Add card to \(column.title)")
        }
        .padding(10)
        .frame(width: 228)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            if dropColumnID == column.id {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.accentColor, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: KanbanCardDrag.self) { items, _ in
            guard let item = items.first, item.blockID == blockID,
                  let index = board.cards.firstIndex(where: { $0.id == item.cardID }),
                  board.cards[index].columnID != column.id,
                  board.columns.contains(where: { $0.id == column.id }) else { return false }
            board.cards[index].columnID = column.id
            return true
        } isTargeted: { targeted in
            if targeted {
                dropColumnID = column.id
            } else if dropColumnID == column.id {
                dropColumnID = nil
            }
        }
    }

    private func cardView(_ card: KanbanCard) -> some View {
        Button {
            cardToEdit = card
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Text(card.title)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if !card.description.isEmpty {
                    Text(card.description)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
                Text(KanbanDate.label(for: card.day))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if !card.tags.isEmpty {
                    Text(card.tags.joined(separator: " · "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(KanbanCardDrag(blockID: blockID, cardID: card.id))
        .contextMenu {
            Button("Edit Card…") { cardToEdit = card }
            Button("Delete Card…", role: .destructive) { cardToDelete = card }
        }
    }

    private func nameColumn(_ column: KanbanColumn?) {
        columnToRename = column?.id
        columnName = column?.title ?? ""
        isNamingColumn = true
    }

    private func saveColumnName() {
        let title = columnName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        if let id = columnToRename {
            guard let index = board.columns.firstIndex(where: { $0.id == id }) else { return }
            board.columns[index].title = title
        } else {
            board.columns.append(KanbanColumn(title: title))
        }
    }
}

private struct KanbanCardDrag: Codable, Transferable {
    let blockID: UUID
    let cardID: UUID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: UTType(exportedAs: "app.poka.notes.kanban-card"))
    }
}

private struct KanbanCardEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft: KanbanCard
    @State private var date: Date
    @State private var tags: String
    let columns: [KanbanColumn]
    let onSave: (KanbanCard) -> Void

    init(card: KanbanCard, columns: [KanbanColumn], onSave: @escaping (KanbanCard) -> Void) {
        _draft = State(initialValue: card)
        _date = State(initialValue: KanbanDate.date(for: card.day) ?? .now)
        _tags = State(initialValue: card.tags.joined(separator: ", "))
        self.columns = columns
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Card").font(.headline)
            Form {
                TextField("Title", text: $draft.title)
                DatePicker("Date", selection: $date, displayedComponents: .date)
                Picker("Column", selection: $draft.columnID) {
                    ForEach(columns) { Text($0.title).tag($0.id) }
                }
                TextField("Description", text: $draft.description, axis: .vertical)
                    .lineLimit(3...8)
                TextField("Tags", text: $tags, prompt: Text("Separate tags with commas"))
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding()
        #if os(macOS)
        .frame(width: 460, height: 400)
        #endif
    }

    private func save() {
        draft.title = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.title.isEmpty else { return }
        draft.day = KanbanDate.day(for: date)
        var seen: Set<String> = []
        draft.tags = tags.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        onSave(draft)
        dismiss()
    }
}
