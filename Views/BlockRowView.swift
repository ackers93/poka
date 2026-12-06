import SwiftUI
import AVKit
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct BlockRowView: View {
    @Binding var block: Block
    let noteStore: NoteStore
    @Binding var pagePickerID: UUID?
    var media: NoteMedia?
    var listMarker: String?
    var slashState: SlashCommandState?
    var selectedSlashCommandIndex: Int
    var isFocused: Bool
    var focusedBlockID: Binding<UUID?>
    let onTextChange: (String) -> Void
    let onSelectSlashCommand: (SlashCommand) -> Void
    let onPressReturn: () -> Void
    let onPressDeleteWhenEmpty: () -> Bool
    let onPressDeleteDivider: () -> Bool
    let onPressReturnFromDivider: () -> Void
    let onMoveSlashSelection: (Int) -> Bool
    let onDismissSlashCommand: () -> Bool
    let onAddBlock: () -> Void
    let onChangeKind: (BlockKind) -> Void
    let onSaveReusableBlock: () -> Void
    let onDeleteBlock: () -> Void
    let onDragStart: () -> Void
    let isToggleExpanded: Bool
    let onToggleExpanded: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                BlockControls(
                    isVisible: isFocused || isHovering,
                    currentKind: block.kind,
                    onAddBlock: onAddBlock,
                    onChangeKind: onChangeKind,
                    onSaveReusableBlock: onSaveReusableBlock,
                    onDeleteBlock: onDeleteBlock,
                    onDragStart: onDragStart,
                    blockID: block.id
                )
                .padding(.top, controlTopPadding)

                if let listMarker {
                    Text(listMarker)
                        .font(markerFont)
                        .foregroundStyle(.secondary)
                        .frame(width: 20, alignment: .trailing)
                        .padding(.top, markerTopPadding)
                }

                if block.kind == .columns {
                    Button { block.addColumn() } label: {
                        Label("Add column", systemImage: "plus.rectangle")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                } else if block.kind == .pageLink {
                    PageLinkRow(block: $block, store: noteStore, pickerID: $pagePickerID)
                } else if let media {
                    MediaPreview(media: media).id(media.url)
                } else if block.kind == .toggle {
                    Button(action: onToggleExpanded) {
                        Image(systemName: isToggleExpanded ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.semibold))
                            .frame(width: 14, height: 22)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    field
                } else if block.kind == .quote {
                    field
                        .padding(.leading, 14)
                        .padding(.vertical, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(.primary.opacity(0.65))
                                .frame(width: 3)
                                .allowsHitTesting(false)
                        }
                        .padding(.vertical, 3)
                        .accessibilityLabel("Quote")
                } else if block.kind == .table {
                    TableBlockView(rows: Binding(
                        get: { block.tableRows ?? Block.newTable(title: block.text) },
                        set: { block.tableRows = $0 }
                    ))
                } else if block.kind == .kanban, let board = block.kanban {
                    KanbanBoardView(blockID: block.id, board: Binding(
                        get: { block.kanban ?? board },
                        set: { block.kanban = $0 }
                    ))
                } else if block.kind == .divider {
                    #if os(macOS)
                    MacDividerView(
                        isFocused: isFocused,
                        focusedBlockID: focusedBlockID,
                        blockID: block.id,
                        onPressDelete: onPressDeleteDivider,
                        onPressReturn: onPressReturnFromDivider
                    )
                    #else
                    Rectangle()
                        .fill(Color.secondary.opacity(0.35))
                        .frame(maxWidth: .infinity)
                        .frame(height: 1)
                        .padding(.vertical, 12)
                    #endif
                } else {
                    field
                }
            }

            if isFocused, slashState != nil {
                SlashCommandMenu(
                    filter: slashState?.filter ?? "",
                    selectedIndex: selectedSlashCommandIndex
                ) { kind in
                    onSelectSlashCommand(kind)
                }
                .padding(.leading, listMarker == nil ? 0 : 28)
                .padding(.top, 4)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            focusedBlockID.wrappedValue = block.id
        }
        .onHover { isHovering = $0 }
    }

    @ViewBuilder
    private var field: some View {
        #if os(macOS)
        MacBlockTextView(
            text: bindingText,
            kind: block.kind,
            isFocused: isFocused,
            focusedBlockID: focusedBlockID,
            blockID: block.id,
            onTextChange: onTextChange,
            onPressReturn: onPressReturn,
            onPressDeleteWhenEmpty: onPressDeleteWhenEmpty,
            onMoveSlashSelection: onMoveSlashSelection,
            onDismissSlashCommand: onDismissSlashCommand
        )
        .frame(minHeight: 22)
        .padding(.vertical, verticalPadding)
        #else
        TextField("", text: bindingText, axis: usesMultilineField ? .vertical : .horizontal)
            .textFieldStyle(.plain)
            .font(contentFont)
            .foregroundStyle(.primary)
            .lineLimit(usesMultilineField ? 2...30 : 1...4)
            .padding(.vertical, verticalPadding)
            .onChange(of: block.text) { _, newValue in
                onTextChange(newValue)
            }
            .textInputAutocapitalization(.sentences)
        #endif
    }

    private var usesMultilineField: Bool {
        true
    }

    private var bindingText: Binding<String> {
        Binding(
            get: { block.text },
            set: { block.text = $0 }
        )
    }

    private var contentFont: Font {
        switch block.kind {
        case .heading1: .system(size: 30, weight: .bold)
        case .heading2: .title.bold()
        case .heading3: .title3.weight(.semibold)
        case .code: .body.monospaced()
        default: .body
        }
    }

    private var verticalPadding: CGFloat {
        switch block.kind {
        case .heading1: 4
        case .heading2, .heading3: 2
        default: 1
        }
    }

    private var markerFont: Font {
        .body
    }

    private var markerTopPadding: CGFloat {
        0
    }

    private var controlTopPadding: CGFloat {
        switch block.kind {
        case .heading1: 10
        case .heading2: 6
        case .heading3: 4
        default: 0
        }
    }
}

private struct MediaPreview: View {
    let media: NoteMedia
    @State private var player: AVPlayer?
    @State private var thumbnail: CGImage?

    var body: some View {
        Group {
            if let player {
                VideoPlayer(player: player)
                    .frame(height: 240)
            } else if let thumbnail {
                Image(decorative: thumbnail, scale: 1)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 360)
                    .accessibilityLabel(media.url.lastPathComponent)
            } else {
                Label(media.url.lastPathComponent, systemImage: media.isVideo ? "film" : "photo")
            }
        }
        .task {
            let url = media.url
            if media.isVideo {
                if FileManager.default.fileExists(atPath: url.path) { player = AVPlayer(url: url) }
            } else {
                thumbnail = await Task.detached(priority: .utility) {
                    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil as CGImage? }
                    let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                    kCGImageSourceCreateThumbnailWithTransform: true,
                                                    kCGImageSourceThumbnailMaxPixelSize: 1400]
                    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
                }.value
            }
        }
        .onDisappear { player?.pause() }
    }
}

private struct BlockControls: View {
    let isVisible: Bool
    let currentKind: BlockKind
    let onAddBlock: () -> Void
    let onChangeKind: (BlockKind) -> Void
    let onSaveReusableBlock: () -> Void
    let onDeleteBlock: () -> Void
    let onDragStart: () -> Void
    let blockID: UUID

    private var conversionOptions: [BlockKind] {
        switch currentKind {
        case .columns: []
        case .kanban: [.columns]
        case .toggle: BlockKind.allCases.filter { $0 != .kanban }
        default: BlockKind.allCases
        }
    }

    var body: some View {
        HStack(spacing: 2) {
            Button(action: onAddBlock) {
                Image(systemName: "plus")
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .help(currentKind == .toggle ? "Add nested block" : "Add block below")
            .accessibilityLabel(currentKind == .toggle ? "Add nested block" : "Add block below")

            Menu {
                ForEach(conversionOptions) { kind in
                    Button {
                        onChangeKind(kind)
                    } label: {
                        Label(kind.menuTitle, systemImage: kind.systemImage)
                    }
                    .disabled(kind == currentKind)
                }

                Divider()

                Button(action: onSaveReusableBlock) {
                    Label("Save as Reusable Block", systemImage: "square.on.square")
                }

                Button(role: .destructive, action: onDeleteBlock) {
                    Label("Delete block", systemImage: "trash")
                }
            } label: {
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .menuStyle(.borderlessButton)
            .help("Drag to move · Click for block options")
            .accessibilityLabel("Block options")
            .onDrag {
                onDragStart()
                let provider = NSItemProvider()
                let data = Data(blockID.uuidString.utf8)
                provider.registerDataRepresentation(forTypeIdentifier: UTType.pokaBlock.identifier, visibility: .ownProcess) { completion in
                    completion(data, nil)
                    return nil
                }
                return provider
            }
        }
        .foregroundStyle(.tertiary)
        .frame(width: 46, alignment: .leading)
        .opacity(isVisible ? 1 : 0)
        .allowsHitTesting(isVisible)
        .animation(.easeOut(duration: 0.12), value: isVisible)
    }
}

#if os(macOS)
private struct MacDividerView: NSViewRepresentable {
    let isFocused: Bool
    var focusedBlockID: Binding<UUID?>
    let blockID: UUID
    let onPressDelete: () -> Bool
    let onPressReturn: () -> Void

    func makeNSView(context: Context) -> DividerNSView {
        let view = DividerNSView()
        view.onFocus = { focusedBlockID.wrappedValue = blockID }
        view.onPressDelete = onPressDelete
        view.onPressReturn = onPressReturn
        return view
    }

    func updateNSView(_ view: DividerNSView, context: Context) {
        view.onFocus = { focusedBlockID.wrappedValue = blockID }
        view.onPressDelete = onPressDelete
        view.onPressReturn = onPressReturn
        if isFocused, view.window?.firstResponder !== view {
            DispatchQueue.main.async {
                _ = view.window?.makeFirstResponder(view)
            }
        }
    }
}

private final class DividerNSView: NSView {
    var onFocus: () -> Void = {}
    var onPressDelete: () -> Bool = { false }
    var onPressReturn: () -> Void = {}

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        onFocus()
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: bounds.midY.rounded(), width: bounds.width, height: 1)).fill()
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 25)
    }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36, !event.modifierFlags.contains(.shift) {
            onPressReturn()
            return
        }
        if (event.keyCode == 51 || event.keyCode == 117), onPressDelete() {
            return
        }
        super.keyDown(with: event)
    }
}

private struct MacBlockTextView: NSViewRepresentable {
    @Binding var text: String
    let kind: BlockKind
    let isFocused: Bool
    var focusedBlockID: Binding<UUID?>
    let blockID: UUID
    let onTextChange: (String) -> Void
    let onPressReturn: () -> Void
    let onPressDeleteWhenEmpty: () -> Bool
    let onMoveSlashSelection: (Int) -> Bool
    let onDismissSlashCommand: () -> Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> BlockNSTextView {
        let view = BlockNSTextView()
        view.delegate = context.coordinator
        configure(view)
        return view
    }

    func updateNSView(_ view: BlockNSTextView, context: Context) {
        context.coordinator.parent = self
        configure(view)
        if view.string != text {
            view.string = text
            view.invalidateIntrinsicContentSize()
        }
        if isFocused, view.window?.firstResponder !== view {
            DispatchQueue.main.async {
                guard view.window?.makeFirstResponder(view) == true else { return }
                view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
            }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BlockNSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(for: width))
    }

    private func configure(_ view: BlockNSTextView) {
        view.font = font
        view.textColor = .labelColor
        view.onPressReturn = onPressReturn
        view.onPressDeleteWhenEmpty = onPressDeleteWhenEmpty
        view.onMoveSlashSelection = onMoveSlashSelection
        view.onDismissSlashCommand = onDismissSlashCommand
    }

    private var font: NSFont {
        switch kind {
        case .heading1: .systemFont(ofSize: 30, weight: .bold)
        case .heading2: .systemFont(ofSize: 22, weight: .bold)
        case .heading3: .systemFont(ofSize: 20, weight: .semibold)
        case .code: .monospacedSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        default: .systemFont(ofSize: NSFont.systemFontSize)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacBlockTextView

        init(_ parent: MacBlockTextView) {
            self.parent = parent
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.focusedBlockID.wrappedValue = parent.blockID
        }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
            parent.onTextChange(view.string)
            view.invalidateIntrinsicContentSize()
        }
    }
}

private final class BlockNSTextView: NSTextView {
    var onPressReturn: () -> Void = {}
    var onPressDeleteWhenEmpty: () -> Bool = { false }
    var onMoveSlashSelection: (Int) -> Bool = { _ in false }
    var onDismissSlashCommand: () -> Bool = { false }

    init() {
        let container = NSTextContainer(size: NSSize(width: 1, height: CGFloat.greatestFiniteMagnitude))
        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(container)
        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)
        super.init(frame: .zero, textContainer: container)
        isRichText = false
        isEditable = true
        isSelectable = true
        drawsBackground = false
        isHorizontallyResizable = false
        isVerticallyResizable = true
        textContainerInset = .zero
        textContainer?.lineFragmentPadding = 0
        textContainer?.widthTracksTextView = true
        autoresizingMask = [.width]
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func height(for width: CGFloat) -> CGFloat {
        guard let layoutManager, let textContainer else { return 22 }
        textContainer.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
        layoutManager.ensureLayout(for: textContainer)
        let textBottom = layoutManager.usedRect(for: textContainer).maxY
        let caretBottom = layoutManager.extraLineFragmentRect.maxY
        return max(22, ceil(max(textBottom, caretBottom) + textContainerInset.height * 2))
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: height(for: max(1, bounds.width)))
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:
            if string.isEmpty && onPressDeleteWhenEmpty() {
                return
            }
            super.keyDown(with: event)
            return
        case 36:
            if event.modifierFlags.contains(.shift) {
                super.keyDown(with: event)
            } else {
                onPressReturn()
            }
            return
        case 126 where onMoveSlashSelection(-1):
            return
        case 125 where onMoveSlashSelection(1):
            return
        case 53 where onDismissSlashCommand():
            return
        default:
            super.keyDown(with: event)
        }
    }
}
#endif

private struct TableBlockView: View {
    @Binding var rows: [[String]]
    @State private var sortedColumn: Int?
    @State private var ascending = true

    var body: some View {
        VStack(alignment: .leading) {
            ScrollView(.horizontal) {
                Grid(horizontalSpacing: 4, verticalSpacing: 4) {
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow {
                            if row == 0 {
                                Color.clear.frame(width: 24, height: 1)
                            } else {
                                Menu {
                                    Button("Insert Row Above") { insertRow(at: row) }
                                    Button("Insert Row Below") { insertRow(at: row + 1) }
                                    Button("Remove Row") { rows.remove(at: row) }
                                } label: {
                                    Image(systemName: "ellipsis.circle")
                                }
                                .accessibilityLabel("Options for row \(row)")
                            }
                            ForEach(rows[row].indices, id: \.self) { column in
                                HStack(spacing: 2) {
                                    TextField(row == 0 ? "Heading" : "", text: cell(row, column))
                                        .textFieldStyle(.plain)
                                        .fontWeight(row == 0 ? .semibold : .regular)
                                    if row == 0 {
                                        columnMenu(column)
                                    }
                                }
                                .padding(6)
                                .frame(width: 150)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 4))
                            }
                        }
                    }
                }
            }
            HStack {
                Button("Add Row") { insertRow(at: rows.count) }
                Button("Add Column") { insertColumn(at: rows.first?.count ?? 0) }
            }
            .controlSize(.small)
        }
    }

    private func cell(_ row: Int, _ column: Int) -> Binding<String> {
        Binding {
            guard rows.indices.contains(row), rows[row].indices.contains(column) else { return "" }
            return rows[row][column]
        } set: { value in
            guard rows.indices.contains(row), rows[row].indices.contains(column) else { return }
            rows[row][column] = value
            if row > 0, sortedColumn == column { validateSort() }
        }
    }

    private func columnMenu(_ column: Int) -> some View {
        Menu {
            Button("Sort Ascending") { sort(column, ascending: true) }
            Button("Sort Descending") { sort(column, ascending: false) }
            Divider()
            Button("Insert Column Left") { insertColumn(at: column) }
            Button("Insert Column Right") { insertColumn(at: column + 1) }
            Button("Remove Column") {
                if let active = sortedColumn {
                    if active == column { sortedColumn = nil }
                    if active > column { sortedColumn = active - 1 }
                }
                rows = rows.map { row in
                    var copy = row
                    copy.remove(at: column)
                    return copy
                }
            }
            .disabled(rows.first?.count == 1)
        } label: {
            Image(systemName: sortedColumn == column ? (ascending ? "chevron.up" : "chevron.down") : "chevron.down")
                .font(.caption.weight(.semibold))
                .frame(width: 18, height: 18)
                .foregroundStyle(sortedColumn == column ? Color.accentColor : Color.secondary)
                .background {
                    if sortedColumn == column {
                        RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.16))
                    }
                }
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Options for column \(column + 1)")
        .accessibilityValue(sortedColumn == column ? (ascending ? "Sorted ascending" : "Sorted descending") : "")
    }

    private func sort(_ column: Int, ascending: Bool) {
        guard let header = rows.first else { return }
        sortedColumn = column
        self.ascending = ascending
        rows = [header] + rows.dropFirst().sorted {
            let order = $0[column].localizedStandardCompare($1[column])
            return order == (ascending ? .orderedAscending : .orderedDescending)
        }
    }

    private func validateSort() {
        guard let column = sortedColumn else { return }
        let data = rows.dropFirst()
        let reversedOrder: ComparisonResult = ascending ? .orderedDescending : .orderedAscending
        if zip(data, data.dropFirst()).contains(where: {
            $0.0[column].localizedStandardCompare($0.1[column]) == reversedOrder
        }) {
            sortedColumn = nil
        }
    }

    private func insertRow(at index: Int) {
        rows.insert(Array(repeating: "", count: rows.first?.count ?? 0), at: index)
        validateSort()
    }

    private func insertColumn(at index: Int) {
        if let active = sortedColumn, index <= active { sortedColumn = active + 1 }
        rows = rows.enumerated().map { offset, row in
            var copy = row
            copy.insert(offset == 0 ? "Column \(index + 1)" : "", at: index)
            return copy
        }
    }
}

private struct PageLinkRow: View {
    @Environment(VaultService.self) private var vault
    @Binding var block: Block
    let store: NoteStore
    @Binding var pickerID: UUID?

    private func path(for note: Note) -> String {
        guard let root = vault.rootURL else { return "" }
        return note.fileURL.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
    }

    private var target: Note? {
        guard let id = block.linkedPageID else {
            return store.notes.first { path(for: $0) == block.text }
        }
        let matches = store.notes.filter { $0.frontmatter.pageID == id }
        return matches.count == 1 ? matches.first : matches.first { path(for: $0) == block.text }
    }

    var body: some View {
        let target = self.target
        Button {
            if let target { store.select(target) }
            else { pickerID = block.id }
        } label: {
            HStack(spacing: 7) {
                if let icon = target?.frontmatter.icon { Text(icon) }
                else { Image(systemName: "doc") }
                Text(target?.title ?? (block.text.isEmpty ? "Select a page…" : block.text))
                    .underline(target != nil)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Change linked page") { pickerID = block.id }
        }
        .popover(isPresented: Binding(
            get: { pickerID == block.id },
            set: { if !$0 && pickerID == block.id { pickerID = nil } }
        )) {
            PageLinkPicker(notes: store.notes.filter { $0.id != store.selectedNoteID }, path: path) { note in
                var updated = block
                updated.text = path(for: note)
                updated.linkedPageID = nil
                block = updated
                pickerID = nil
            }
        }
    }
}

private struct PageLinkPicker: View {
    let notes: [Note]
    let path: (Note) -> String
    let choose: (Note) -> Void
    @State private var query = ""
    @State private var index = 0
    @FocusState private var searching: Bool

    var body: some View {
        let matches = notes.filter {
            query.isEmpty || $0.title.localizedStandardContains(query) || path($0).localizedStandardContains(query)
        }
        VStack(alignment: .leading, spacing: 8) {
            Text("Select a page").font(.headline)
            TextField("Search for a page…", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($searching)
                .onChange(of: query) { index = 0 }
                .onSubmit { if matches.indices.contains(index) { choose(matches[index]) } }
                .onKeyPress(.downArrow) {
                    index = min(index + 1, max(0, matches.count - 1))
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    index = max(0, index - 1)
                    return .handled
                }
            if matches.isEmpty {
                Text(notes.isEmpty ? "No other pages in this vault" : "No matching pages")
                    .foregroundStyle(.secondary)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(matches.enumerated()), id: \.element.id) { offset, note in
                                Button { choose(note) } label: {
                                    HStack {
                                        if let icon = note.frontmatter.icon { Text(icon) }
                                        else { Image(systemName: "doc") }
                                        VStack(alignment: .leading) {
                                            Text(note.title).lineLimit(1)
                                            Text(path(note)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    .padding(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(offset == index ? Color.secondary.opacity(0.13) : .clear,
                                                in: RoundedRectangle(cornerRadius: 5))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .id(note.id)
                            }
                        }
                    }
                    .frame(height: min(240, CGFloat(matches.count * 50)))
                    .onChange(of: index) { if matches.indices.contains(index) { reader.scrollTo(matches[index].id) } }
                }
            }
        }
        .padding(12)
        .frame(width: 310)
        .onAppear { searching = true }
        .presentationCompactAdaptation(.popover)
    }
}
