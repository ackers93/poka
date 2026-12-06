import SwiftUI
import UniformTypeIdentifiers

struct BlockEditorView: View {
    @Environment(VaultService.self) private var vault
    @State private var mediaInsertion: InsertionPoint?
    @State private var importError: String?
    @Bindable var noteStore: NoteStore
    @State private var pagePickerID: UUID?
    @State private var focusedBlockID: UUID?
    @State private var slashStates: [UUID: SlashCommandState] = [:]
    @State private var selectedSlashCommandIndices: [UUID: Int] = [:]
    @State private var selectedIDs: Set<UUID> = []
    @State private var reusableBlockDraft: ReusableBlockDraft?
    @State private var reusableBlockName = ""
    @State private var reusableBlockInsertion: ReusableBlockInsertion?
    private let selectionGutter: CGFloat = 12

    private struct InsertionPoint: Equatable {
        let blockID: UUID?
        let after: Bool
    }

    private struct ReusableBlockDraft {
        let noteID: String
        let blocks: [Block]
    }

    private struct ReusableBlockInsertion: Identifiable {
        let id = UUID()
        let noteID: String
        let anchorID: UUID?
        let commandText: String?
        let library: [ReusableBlock]
    }

    @GestureState private var selectingRange = false
    @GestureState private var insertionPoint: InsertionPoint?
    @State private var rowFrames: [UUID: CGRect] = [:]
    @FocusState private var selectionFocused: Bool
    @State private var draggedBlockID: UUID?
    @State private var expandedToggleIDs: Set<UUID> = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                blockTree(noteStore.editorBlocks)

                Color.clear
                    .frame(height: 120)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedIDs.removeAll()
                        appendParagraphAtEnd()
                    }
                    .overlay(alignment: .top) {
                        if mediaInsertion?.blockID == nil, mediaInsertion != nil {
                            Rectangle().fill(Color.accentColor).frame(height: 2)
                        }
                    }
                    .onDrop(of: BlockDropDelegate.types, delegate: dropDelegate(for: nil))
            }
            .coordinateSpace(name: "blockSelection")
            .onPreferenceChange(BlockFrames.self) { rowFrames = $0 }
            .padding(.horizontal, 8)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(noteStore.selectedNote?.title ?? "Note")
        .alert("Media import", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") { importError = nil }
        } message: {
            Text(importError ?? "")
        }
        .alert("Save as Reusable Block", isPresented: Binding(
            get: { reusableBlockDraft != nil },
            set: { if !$0 { reusableBlockDraft = nil } }
        ), presenting: reusableBlockDraft) { draft in
            TextField("Name", text: $reusableBlockName)
            Button("Save") {
                if noteStore.selectedNoteID == draft.noteID,
                   noteStore.saveReusableBlock(named: reusableBlockName, blocks: draft.blocks) {
                    selectedIDs.removeAll()
                }
            }
            .disabled(reusableBlockName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Save a copy to insert in any note in this vault.")
        }
        .sheet(item: $reusableBlockInsertion) { insertion in
            ReusableBlockPicker(library: insertion.library) { reusableBlock in
                insertReusableBlock(reusableBlock, at: insertion)
                reusableBlockInsertion = nil
            }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                NoteIconPicker(icon: noteStore.selectedNote?.frontmatter.icon) { icon in
                    noteStore.setSelectedNoteIcon(icon)
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showReusableBlocks(at: focusedBlockID)
                } label: {
                    Label("Insert Reusable Block", systemImage: "square.on.square")
                }
                .help("Insert a reusable block")
            }
        }
        #if os(macOS)
        .navigationSubtitle(noteStore.selectedNote?.fileURL.lastPathComponent ?? "")
        #endif
        .onAppear {
            if focusedBlockID == nil {
                focusedBlockID = noteStore.editorBlocks.first?.id
            }
        }
        .onChange(of: noteStore.selectedNoteID) { _, _ in
            pagePickerID = nil
            slashStates = [:]
            selectedSlashCommandIndices = [:]
            selectedIDs = []
            reusableBlockDraft = nil
            reusableBlockInsertion = nil
            draggedBlockID = nil
            expandedToggleIDs = []
            focusedBlockID = noteStore.editorBlocks.first?.id
        }
        #if os(macOS)
        .onKeyPress(phases: .down) { press in
            guard let blockID = focusedBlockID, slashStates[blockID] != nil else {
                return .ignored
            }

            switch press.key {
            case .upArrow:
                moveSlashCommandSelection(for: blockID, by: -1)
                return .handled
            case .downArrow:
                moveSlashCommandSelection(for: blockID, by: 1)
                return .handled
            case .escape:
                slashStates[blockID] = nil
                selectedSlashCommandIndices[blockID] = nil
                return .handled
            default:
                return .ignored
            }
        }
        #endif
        .safeAreaInset(edge: .bottom) {
            if !selectedIDs.isEmpty {
                HStack {
                    Text("\(selectedIDs.count) selected")
                    Button("Save as Reusable Block") { beginSavingReusableBlock(selectedIDs) }
                    Button("Delete", role: .destructive) { deleteSelection() }
                    Button("Deselect") { selectedIDs.removeAll() }
                }
                .padding(6)
                #if os(macOS)
                .background(SelectionKeyboardTarget(
                    delete: deleteSelection,
                    deselect: { selectedIDs.removeAll() }
                ))
                #else
                .focusable()
                .focused($selectionFocused)
                .onAppear { selectionFocused = true }
                .onKeyPress(keys: [.delete, .deleteForward]) { _ in
                    deleteSelection()
                    return .handled
                }
                .onKeyPress(.escape) {
                    selectedIDs.removeAll()
                    return .handled
                }
                #endif
            } else {
                Text("Drag in the left margin to select blocks · Type / for block types · ↩ for a new block")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
            }
        }
    }

    private func blockTree(_ blocks: [Block]) -> AnyView {
        AnyView(ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
            VStack(alignment: .leading, spacing: 2) {
                blockRow(at: index, siblings: blocks, block: block)
                    .simultaneousGesture(TapGesture().onEnded { selectedIDs.removeAll() })
                    .padding(.leading, selectionGutter)
                    .overlay(alignment: .leading) {
                        Color.clear
                            .frame(width: selectionGutter)
                            .contentShape(Rectangle())
                            .help("Drag to select blocks")
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("blockSelection"))
                                .updating($selectingRange) { _, active, _ in active = true }
                                .onChanged { drag in
                                    let range = min(drag.startLocation.y, drag.location.y)...max(drag.startLocation.y, drag.location.y)
                                    selectedIDs = Set(rowFrames.compactMap { id, frame in
                                        frame.minX <= drag.startLocation.x && drag.startLocation.x <= frame.maxX && range.overlaps(frame.minY...frame.maxY) ? id : nil
                                    })
                                    focusedBlockID = nil
                                    #if !os(macOS)
                                    selectionFocused = true
                                    #endif
                                })
                    }
                    .background(selectedIDs.contains(block.id) ? Color.accentColor.opacity(0.15) : Color.clear)
                    .background(GeometryReader { proxy in
                        Color.clear.preference(key: BlockFrames.self, value: [block.id: proxy.frame(in: .named("blockSelection"))])
                    })
                    .overlay {
                        if selectedIDs.contains(block.id), !selectingRange {
                            // Capture the drag above text views, cell editors and the selection gutter.
                            Color.clear
                                .contentShape(Rectangle())
                                .gesture(selectionMoveGesture)
                                .onTapGesture { selectedIDs.removeAll() }
                                .help("Drag selected blocks to move them")
                        }
                    }
                    .overlay(alignment: (mediaInsertion ?? insertionPoint)?.after == true ? .bottom : .top) {
                        if (mediaInsertion ?? insertionPoint)?.blockID == block.id {
                            Rectangle().fill(Color.accentColor).frame(height: 2)
                                .allowsHitTesting(false)
                        }
                    }
                    .onDrop(of: BlockDropDelegate.types, delegate: dropDelegate(for: block.id))

                if block.kind == .columns {
                    ColumnsView(block: binding(for: block)) { column in
                        VStack(alignment: .leading, spacing: 2) {
                            blockTree(column.children)
                            if column.children.isEmpty {
                                Button("Add block") { insertChildBlock(in: column.id) }
                                    .buttonStyle(.borderless)
                            }
                        }
                    }
                }
                if block.kind == .toggle, expandedToggleIDs.contains(block.id) {
                    blockTree(block.children)
                        .padding(.leading, 34)
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(.quaternary)
                                .frame(width: 1)
                        }
                }
            }
        })
    }

    private func mediaReference(for block: Block) -> NoteMedia? {
        guard block.kind == .paragraph, let note = noteStore.selectedNote?.fileURL,
              let root = vault.rootURL else { return nil }
        return NoteMedia(markdown: block.text, note: note, vault: root)
    }

    private func dropDelegate(for id: UUID?) -> BlockDropDelegate {
        BlockDropDelegate(destinationID: id, height: id.flatMap { rowFrames[$0]?.height } ?? 0,
                          draggedBlockID: $draggedBlockID, moveBlock: moveBlock,
                          highlight: { after in
            if let after { mediaInsertion = InsertionPoint(blockID: id, after: after) }
            else if mediaInsertion?.blockID == id { mediaInsertion = nil }
        }, importMedia: { providers, after in
            guard let note = noteStore.selectedNote?.fileURL, let root = vault.rootURL else { return false }
            // Start each provider while its DropInfo is valid. Collect results in drag order.
            var results: [Int: Result<URL, Error>] = [:]
            for (index, provider) in providers.enumerated() {
                NoteMedia.importItem(provider, vault: root) { result in
                    results[index] = result
                    guard results.count == providers.count else { return }
                    let ordered = results.sorted { $0.key < $1.key }.map(\.value)
                    let files = ordered.compactMap { try? $0.get() }
                    let blocks = files.map { Block(text: NoteMedia.markdown(for: $0, note: note, vault: root)) }
                    var updated = noteStore.editorBlocks
                    guard noteStore.selectedNote?.fileURL == note, vault.rootURL == root,
                          id.map({ insert(blocks, relativeTo: $0, after: after, in: &updated) }) ?? true else {
                        for file in files { try? FileManager.default.removeItem(at: file) }
                        importError = "The drop location changed. Drop the files again."
                        return
                    }
                    if id == nil { updated.append(contentsOf: blocks) }
                    if !blocks.isEmpty { noteStore.commitEditorBlocks(updated) }
                    let errors = ordered.compactMap { result -> String? in
                        if case .failure(let error) = result { return error.localizedDescription }
                        return nil
                    }
                    if !errors.isEmpty { importError = errors.joined(separator: "\n") }
                }
            }
            return !providers.isEmpty
        })
    }

    private var selectionMoveGesture: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named("blockSelection"))
            .updating($insertionPoint) { drag, point, _ in
                point = dropPosition(at: drag.location)
            }
            .onEnded { drag in
                guard let point = dropPosition(at: drag.location) else { return }
                moveBlocks(selectedIDs, relativeTo: point.blockID, after: point.after)
            }
    }

    private func dropPosition(at location: CGPoint) -> InsertionPoint? {
        let y = location.y
        let nearest = rowFrames.filter { $0.value.minX <= location.x && location.x <= $0.value.maxX }.min {
            max($0.value.minY - y, y - $0.value.maxY) < max($1.value.minY - y, y - $1.value.maxY)
        }
        guard let (id, frame) = nearest, !selectedIDs.contains(id) else { return nil }
        return InsertionPoint(blockID: id, after: y >= frame.midY)
    }

    private func blockRow(at index: Int, siblings: [Block], block: Block) -> some View {
        BlockRowView(
            block: binding(for: block),
            noteStore: noteStore,
            pagePickerID: $pagePickerID,
            media: mediaReference(for: block),
            listMarker: listMarker(for: block, at: index, siblings: siblings),
            slashState: slashStates[block.id],
            selectedSlashCommandIndex: selectedSlashCommandIndices[block.id] ?? 0,
            isFocused: focusedBlockID == block.id,
            focusedBlockID: $focusedBlockID,
            onTextChange: { text in
                updateSlashState(for: block.id, text: text)
                noteStore.commitEditorBlocks(noteStore.editorBlocks)
            },
            onSelectSlashCommand: { command in
                applySlashCommand(blockID: block.id, command: command)
            },
            onPressReturn: {
                if slashStates[block.id] != nil {
                    selectHighlightedSlashCommand(for: block.id)
                } else if block.kind == .toggle {
                    insertChildBlock(in: block.id)
                } else if [.bullet, .numbered].contains(block.kind), block.text.isEmpty {
                    changeBlockKind(blockID: block.id, to: .paragraph)
                } else {
                    let continuationKind: BlockKind = [.bullet, .numbered].contains(block.kind)
                        ? block.kind
                        : .paragraph
                    insertBlock(after: block.id, kind: continuationKind)
                }
            },
            onPressDeleteWhenEmpty: {
                deleteEmptyFocusedBlock(id: block.id)
            },
            onPressDeleteDivider: {
                deleteDivider(id: block.id)
            },
            onPressReturnFromDivider: {
                insertBlock(after: block.id, kind: .paragraph)
            },
            onMoveSlashSelection: { offset in
                guard slashStates[block.id] != nil else { return false }
                moveSlashCommandSelection(for: block.id, by: offset)
                return true
            },
            onDismissSlashCommand: {
                guard slashStates[block.id] != nil else { return false }
                slashStates[block.id] = nil
                selectedSlashCommandIndices[block.id] = nil
                return true
            },
            onAddBlock: {
                if block.kind == .toggle {
                    insertChildBlock(in: block.id)
                } else {
                    insertBlock(after: block.id, kind: .paragraph)
                }
            },
            onChangeKind: { kind in
                changeBlockKind(blockID: block.id, to: kind)
            },
            onSaveReusableBlock: { beginSavingReusableBlock([block.id]) },
            onDeleteBlock: {
                if selectedIDs.contains(block.id) { deleteSelection() }
                else { deleteBlock(id: block.id) }
            },
            onDragStart: {
                if !selectedIDs.contains(block.id) { selectedIDs.removeAll() }
                draggedBlockID = block.id
            },
            isToggleExpanded: expandedToggleIDs.contains(block.id),
            onToggleExpanded: {
                if expandedToggleIDs.contains(block.id) {
                    expandedToggleIDs.remove(block.id)
                } else {
                    expandedToggleIDs.insert(block.id)
                }
            }
        )
    }

    private func binding(for block: Block) -> Binding<Block> {
        Binding(
            get: {
                findBlock(id: block.id, in: noteStore.editorBlocks) ?? block
            },
            set: { updatedBlock in
                guard replaceBlock(updatedBlock, id: block.id, in: &noteStore.editorBlocks) else { return }
                if [.table, .pageLink, .columns, .kanban].contains(updatedBlock.kind) {
                    noteStore.commitEditorBlocks(noteStore.editorBlocks)
                }
            }
        )
    }

    private func listMarker(for block: Block, at index: Int, siblings: [Block]) -> String? {
        switch block.kind {
        case .bullet:
            return "•"
        case .numbered:
            let number = siblings[..<index].filter { $0.kind == .numbered }.count + 1
            return "\(number)."
        default:
            return nil
        }
    }

    private func updateSlashState(for blockID: UUID, text: String) {
        if let state = SlashCommandParser.activeCommand(in: text) {
            slashStates[blockID] = state
            let optionCount = SlashCommandMenu.options(matching: state.filter).count
            if optionCount > 0 {
                selectedSlashCommandIndices[blockID] = min(
                    selectedSlashCommandIndices[blockID] ?? 0,
                    optionCount - 1
                )
            } else {
                selectedSlashCommandIndices[blockID] = nil
            }
        } else {
            slashStates[blockID] = nil
            selectedSlashCommandIndices[blockID] = nil
        }
    }

    private func applySlashCommand(blockID: UUID, command: SlashCommand) {
        guard var block = findBlock(id: blockID, in: noteStore.editorBlocks) else { return }
        if command == .reusableBlock {
            showReusableBlocks(at: blockID, commandText: block.text)
            return
        }
        if let slash = slashStates[blockID] {
            block.text = String(block.text.dropLast(slash.suffixLength))
        }
        guard case .block(let kind) = command else {
            createSubpage(at: block)
            return
        }
        if kind == .kanban, block.kind == .toggle, !block.children.isEmpty {
            _ = replaceBlock(block, id: blockID, in: &noteStore.editorBlocks)
            slashStates[blockID] = nil
            selectedSlashCommandIndices[blockID] = nil
            insertBlock(after: blockID, kind: kind)
            return
        }
        updateBlockKind(&block, to: kind)
        _ = replaceBlock(block, id: blockID, in: &noteStore.editorBlocks)
        slashStates[blockID] = nil
        selectedSlashCommandIndices[blockID] = nil
        noteStore.commitEditorBlocks(noteStore.editorBlocks)

        if kind == .divider {
            insertBlock(after: blockID, kind: .paragraph)
        }
        focusedBlockID = kind == .columns ? block.children.first?.children.first?.id : blockID
    }

    private func beginSavingReusableBlock(_ ids: Set<UUID>) {
        guard let noteID = noteStore.selectedNoteID else { return }
        var remaining = noteStore.editorBlocks
        let blocks = extract(ids, from: &remaining)
        guard !blocks.isEmpty else { return }
        reusableBlockName = ""
        reusableBlockDraft = ReusableBlockDraft(noteID: noteID, blocks: blocks)
    }

    private func showReusableBlocks(at anchorID: UUID?, commandText: String? = nil) {
        guard let noteID = noteStore.selectedNoteID, let library = noteStore.loadReusableBlocks() else { return }
        if let anchorID, commandText != nil {
            slashStates[anchorID] = nil
            selectedSlashCommandIndices[anchorID] = nil
        }
        reusableBlockInsertion = ReusableBlockInsertion(
            noteID: noteID, anchorID: anchorID, commandText: commandText, library: library
        )
    }

    private func insertReusableBlock(_ reusableBlock: ReusableBlock, at insertion: ReusableBlockInsertion) {
        guard noteStore.selectedNoteID == insertion.noteID else { return }
        let copies = noteStore.instantiateReusableBlock(reusableBlock)
        guard let first = copies.first else { return }
        var blocks = noteStore.editorBlocks

        if let id = insertion.anchorID {
            guard var anchor = findBlock(id: id, in: blocks) else {
                noteStore.errorMessage = "The insertion location changed. Choose a block and try again."
                return
            }
            if let commandText = insertion.commandText {
                guard anchor.text == commandText, let command = SlashCommandParser.activeCommand(in: commandText) else {
                    noteStore.errorMessage = "The insertion location changed. Choose a block and try again."
                    return
                }
                anchor.text = String(anchor.text.dropLast(command.suffixLength))
                _ = replaceBlock(anchor, id: id, in: &blocks)
            }
            guard insert(copies, relativeTo: id, after: true, in: &blocks) else { return }
            if anchor.kind == .paragraph, anchor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               anchor.children.isEmpty {
                _ = removeBlock(id: id, from: &blocks)
            }
        } else {
            blocks.append(contentsOf: copies)
        }

        selectedIDs.removeAll()
        noteStore.commitEditorBlocks(blocks)
        focusedBlockID = first.kind == .columns ? first.children.first?.children.first?.id : first.id
    }

    private func createSubpage(at block: Block) {
        noteStore.createSubpage { link in
            var blocks = noteStore.editorBlocks
            if block.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && block.children.isEmpty {
                var replacement = Block(id: block.id, kind: .pageLink, text: link.text)
                replacement.linkedPageID = link.linkedPageID
                guard replaceBlock(replacement, id: block.id, in: &blocks) else { return nil }
            } else {
                guard replaceBlock(block, id: block.id, in: &blocks),
                      insertSibling(link, after: block.id, in: &blocks) else { return nil }
            }
            return blocks
        }
    }

    private func changeBlockKind(blockID: UUID, to kind: BlockKind) {
        guard var block = findBlock(id: blockID, in: noteStore.editorBlocks) else { return }
        updateBlockKind(&block, to: kind)
        _ = replaceBlock(block, id: blockID, in: &noteStore.editorBlocks)
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
        focusedBlockID = kind == .columns ? block.children.first?.children.first?.id : blockID

        if kind == .divider {
            insertBlock(after: blockID, kind: .paragraph)
        }
    }

    private func updateBlockKind(_ block: inout Block, to kind: BlockKind) {
        if kind == .columns {
            var content = Block(kind: block.kind, text: block.text, children: block.children)
            content.tableRows = block.tableRows
            content.kanban = block.kanban
            content.linkedPageID = block.linkedPageID
            block = Block(id: block.id, kind: .columns, children: [.column(width: 1, blocks: [content])])
            block.addColumn()
            return
        }
        if kind == .table, block.kind != .table {
            block.tableRows = Block.newTable(title: block.text)
            block.text = ""
        } else if block.kind == .table, kind != .table {
            block.text = MarkdownCodec.serialize([block])
            block.tableRows = nil
        }
        if kind == .kanban, block.kind != .kanban {
            block.kanban = KanbanBoard(title: block.text.trimmingCharacters(in: .whitespacesAndNewlines))
            block.text = ""
        }
        if kind == .pageLink {
            block.text = ""
            pagePickerID = block.id
            slashStates[block.id] = nil
            selectedSlashCommandIndices[block.id] = nil
        }
        block.linkedPageID = nil
        block.kind = kind
        if kind == .divider {
            block.text = ""
        }
    }

    private func insertBlock(after blockID: UUID, kind: BlockKind) {
        let newBlock = Block(kind: kind)
        guard insertSibling(newBlock, after: blockID, in: &noteStore.editorBlocks) else { return }
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
        focusedBlockID = newBlock.id
    }

    private func appendParagraphAtEnd() {
        let block = Block(kind: .paragraph)
        noteStore.editorBlocks.append(block)
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
        focusedBlockID = block.id
    }

    private func insertChildBlock(in toggleID: UUID) {
        let child = Block()
        guard appendChild(child, to: toggleID, in: &noteStore.editorBlocks) else { return }
        expandedToggleIDs.insert(toggleID)
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
        focusedBlockID = child.id
    }

    private func deleteEmptyFocusedBlock(id: UUID) -> Bool {
        guard let block = findBlock(id: id, in: noteStore.editorBlocks), block.text.isEmpty,
              totalBlockCount(noteStore.editorBlocks) > 1
        else { return false }
        let focusTargetID = adjacentBlockID(to: id, in: noteStore.editorBlocks)
        focusedBlockID = focusTargetID
        guard removeBlock(id: id, from: &noteStore.editorBlocks) else { return false }
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
        return true
    }

    private func deleteDivider(id: UUID) -> Bool {
        guard let block = findBlock(id: id, in: noteStore.editorBlocks), block.kind == .divider
        else { return false }

        if totalBlockCount(noteStore.editorBlocks) == 1 {
            _ = replaceBlock(Block(id: id), id: id, in: &noteStore.editorBlocks)
            focusedBlockID = id
        } else {
            _ = removeBlock(id: id, from: &noteStore.editorBlocks)
            focusedBlockID = noteStore.editorBlocks.first?.id
        }
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
        return true
    }

    private func deleteBlock(id: UUID) {
        guard findBlock(id: id, in: noteStore.editorBlocks) != nil else { return }

        if totalBlockCount(noteStore.editorBlocks) == 1 {
            _ = replaceBlock(Block(id: id), id: id, in: &noteStore.editorBlocks)
            focusedBlockID = id
        } else {
            _ = removeBlock(id: id, from: &noteStore.editorBlocks)
            focusedBlockID = noteStore.editorBlocks.first?.id
        }
        noteStore.commitEditorBlocks(noteStore.editorBlocks)
    }

    private func moveBlock(from sourceID: UUID, before destinationID: UUID?) {
        let ids: Set<UUID> = selectedIDs.contains(sourceID) ? selectedIDs : [sourceID]
        moveBlocks(ids, relativeTo: destinationID, after: false)
    }

    private func moveBlocks(_ ids: Set<UUID>, relativeTo destinationID: UUID?, after: Bool) {
        var remaining = noteStore.editorBlocks
        let moving = extract(ids, from: &remaining)
        guard !moving.isEmpty else { return }
        if let destinationID {
            guard insert(moving, relativeTo: destinationID, after: after, in: &remaining) else { return }
        } else {
            remaining.append(contentsOf: moving)
        }
        noteStore.commitEditorBlocks(remaining)
    }

    private func deleteSelection() {
        var remaining = noteStore.editorBlocks
        _ = extract(selectedIDs, from: &remaining)
        if remaining.isEmpty { remaining.append(Block()) }
        selectedIDs.removeAll()
        noteStore.commitEditorBlocks(remaining)
        focusedBlockID = remaining.first?.id
    }

    private func extract(_ ids: Set<UUID>, from blocks: inout [Block]) -> [Block] {
        var extracted: [Block] = []
        for index in blocks.indices {
            if ids.contains(blocks[index].id) {
                extracted.append(blocks[index])
            } else {
                extracted += extract(ids, from: &blocks[index].children)
            }
        }
        blocks.removeAll { ids.contains($0.id) }
        return extracted
    }

    private func insert(_ moving: [Block], relativeTo id: UUID, after: Bool, in blocks: inout [Block]) -> Bool {
        if let position = blocks.firstIndex(where: { $0.id == id }) {
            blocks.insert(contentsOf: moving, at: after ? position + 1 : position)
            return true
        }
        for index in blocks.indices {
            if insert(moving, relativeTo: id, after: after, in: &blocks[index].children) { return true }
        }
        return false
    }

    private func findBlock(id: UUID, in blocks: [Block]) -> Block? {
        for block in blocks {
            if block.id == id { return block }
            if let found = findBlock(id: id, in: block.children) { return found }
        }
        return nil
    }

    private func replaceBlock(_ updated: Block, id: UUID, in blocks: inout [Block]) -> Bool {
        for index in blocks.indices {
            if blocks[index].id == id {
                blocks[index] = updated
                return true
            }
            if replaceBlock(updated, id: id, in: &blocks[index].children) { return true }
        }
        return false
    }

    private func insertSibling(_ newBlock: Block, after id: UUID, in blocks: inout [Block]) -> Bool {
        for index in blocks.indices {
            if blocks[index].id == id {
                blocks.insert(newBlock, at: index + 1)
                return true
            }
            if insertSibling(newBlock, after: id, in: &blocks[index].children) { return true }
        }
        return false
    }

    private func appendChild(_ child: Block, to toggleID: UUID, in blocks: inout [Block]) -> Bool {
        for index in blocks.indices {
            if blocks[index].id == toggleID, (blocks[index].kind == .toggle || blocks[index].columnWidth != nil) {
                blocks[index].children.append(child)
                return true
            }
            if appendChild(child, to: toggleID, in: &blocks[index].children) { return true }
        }
        return false
    }

    private func removeBlock(id: UUID, from blocks: inout [Block]) -> Bool {
        if let index = blocks.firstIndex(where: { $0.id == id }) {
            blocks.remove(at: index)
            return true
        }
        for index in blocks.indices {
            if removeBlock(id: id, from: &blocks[index].children) { return true }
        }
        return false
    }

    private func totalBlockCount(_ blocks: [Block]) -> Int {
        blocks.reduce(0) { $0 + 1 + totalBlockCount($1.children) }
    }

    private func adjacentBlockID(to id: UUID, in blocks: [Block]) -> UUID? {
        let ids = flattenedBlockIDs(in: blocks)
        guard let index = ids.firstIndex(of: id) else { return nil }
        if index > ids.startIndex {
            return ids[ids.index(before: index)]
        }
        let nextIndex = ids.index(after: index)
        return nextIndex < ids.endIndex ? ids[nextIndex] : nil
    }

    private func flattenedBlockIDs(in blocks: [Block]) -> [UUID] {
        blocks.flatMap { [$0.id] + flattenedBlockIDs(in: $0.children) }
    }

    private func moveSlashCommandSelection(for blockID: UUID, by offset: Int) {
        guard let slashState = slashStates[blockID] else { return }
        let options = SlashCommandMenu.options(matching: slashState.filter)
        guard !options.isEmpty else { return }
        let current = selectedSlashCommandIndices[blockID] ?? 0
        selectedSlashCommandIndices[blockID] = (current + offset + options.count) % options.count
    }

    private func selectHighlightedSlashCommand(for blockID: UUID) {
        guard let slashState = slashStates[blockID] else { return }
        let options = SlashCommandMenu.options(matching: slashState.filter)
        guard let command = options[safe: selectedSlashCommandIndices[blockID] ?? 0] else { return }
        applySlashCommand(blockID: blockID, command: command)
    }
}

#if os(macOS)
private struct SelectionKeyboardTarget: NSViewRepresentable {
    let delete: () -> Void
    let deselect: () -> Void

    func makeNSView(context: Context) -> SelectionResponder {
        SelectionResponder()
    }

    func updateNSView(_ view: SelectionResponder, context: Context) {
        view.delete = delete
        view.deselect = deselect
    }
}

private final class SelectionResponder: NSView {
    var delete: () -> Void = {}
    var deselect: () -> Void = {}

    override var acceptsFirstResponder: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            window?.makeFirstResponder(self)
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51, 117:
            if !event.isARepeat { delete() }
        case 53:
            deselect()
        default:
            super.keyDown(with: event)
        }
    }
}
#endif

private struct BlockFrames: PreferenceKey {
    static let defaultValue: [UUID: CGRect] = [:]

    static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension UTType {
    static let pokaBlock = UTType(exportedAs: "app.poka.notes.block")
}

private struct BlockDropDelegate: DropDelegate {
    static let types: [UTType] = [.pokaBlock, .fileURL, .image, .movie]
    let destinationID: UUID?
    let height: CGFloat
    @Binding var draggedBlockID: UUID?
    let moveBlock: (UUID, UUID?) -> Void

    let highlight: (Bool?) -> Void
    let importMedia: ([NSItemProvider], Bool) -> Bool

    func dropExited(info: DropInfo) { highlight(nil) }

    func performDrop(info: DropInfo) -> Bool {
        highlight(nil)
        if !info.hasItemsConforming(to: [.pokaBlock]) {
            return importMedia(info.itemProviders(for: [.fileURL, .image, .movie]), info.location.y >= height / 2)
        }
        guard let sourceID = draggedBlockID else { return false }
        moveBlock(sourceID, destinationID)
        draggedBlockID = nil
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if info.hasItemsConforming(to: [.pokaBlock]) { return DropProposal(operation: .move) }
        highlight(info.location.y >= height / 2)
        return DropProposal(operation: .copy)
    }
}

private struct NoteIconPicker: View {
    let icon: String?
    let onSelect: (String?) -> Void

    @State private var isPresented = false

    var body: some View {
        Button {
            isPresented = true
        } label: {
            Text(icon ?? "📝")
                .font(.system(size: 18))
                .frame(width: 26, height: 26)
                .contentShape(RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            EmojiPalette(selectedIcon: icon) { emoji in
                onSelect(emoji)
                isPresented = false
            }
        }
        .help("Choose note icon")
        .accessibilityLabel("Choose note icon")
    }
}

private struct EmojiPalette: View {
    let selectedIcon: String?
    let onSelect: (String?) -> Void

    @State private var query = ""
    @State private var category = "Frequently used"

    private let categories: [(name: String, icon: String, emojis: [String])] = [
        ("Frequently used", "clock", ["😀", "😊", "😂", "🥰", "😍", "😎", "🤔", "😭", "👍", "👋", "❤️", "🔥", "✨", "⭐️", "✅", "❌", "🎉", "🚀", "💡", "📌", "📝", "📚", "💼", "🏠", "☕️", "🎵", "🌱", "🌍", "⚙️", "🔒"]),
        ("Smileys & people", "face.smiling", ["😀", "😃", "😄", "😁", "😆", "🥹", "😅", "😂", "🙂", "🙃", "🫠", "😉", "😊", "😇", "🥰", "😍", "🤩", "😘", "😗", "☺️", "😚", "😋", "😛", "😜", "🤪", "😎", "🥳", "🤓", "🧐", "🤠", "🥸", "🤗", "🫡", "🤔", "🫢", "🤭", "🤫", "🤥", "😶", "😐", "😑", "😬", "🫤", "🙄", "😏", "😣", "😥", "😮", "🤐", "😯", "😪", "😫", "🥱", "😴", "😌", "🤤", "😓", "😔", "😕", "🫨", "😲", "☹️", "🙁", "😖", "😞", "😟", "😤", "😢", "😭", "😦", "😧", "😨", "😩", "🤯", "😬", "😰", "😱", "🥵", "🥶", "😳", "🤪", "😵", "😡", "😠", "🤬", "😈", "💀", "☠️", "👋", "🤚", "🖐️", "✋", "🫱", "🫲", "👌", "🤌", "🤏", "✌️", "🤞", "🫶", "🤟", "🤘", "🤙", "👈", "👉", "👆", "👇", "☝️", "👍", "👎", "✊", "👊", "🤝", "🙏", "💪", "❤️", "🧡", "💛", "💚", "💙", "💜", "🖤", "🤍", "🤎", "💔", "❣️", "💕", "💖", "💗", "💓", "💞", "💘"]),
        ("Animals & nature", "leaf", ["🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼", "🐨", "🐯", "🦁", "🐮", "🐷", "🐸", "🐵", "🐔", "🐧", "🐦", "🦄", "🐝", "🦋", "🐢", "🐙", "🐳", "🐬", "🌸", "🌹", "🌺", "🌻", "🌼", "🌷", "🌱", "🪴", "🌲", "🌳", "🌴", "🍀", "☘️", "🌿", "🍁", "🍂", "🍄", "🌍", "🌎", "🌏", "🌙", "⭐️", "🌟", "✨", "⚡️", "🔥", "🌈", "☀️", "🌤️", "⛅️", "🌧️", "❄️"]),
        ("Food & drink", "fork.knife", ["🍏", "🍎", "🍐", "🍊", "🍋", "🍌", "🍉", "🍇", "🍓", "🫐", "🍈", "🍒", "🍑", "🥭", "🍍", "🥥", "🥝", "🍅", "🥑", "🥦", "🥕", "🌽", "🌶️", "🥐", "🍞", "🧀", "🥚", "🍔", "🍟", "🍕", "🌭", "🌮", "🌯", "🥗", "🍝", "🍜", "🍣", "🍱", "🍙", "🍘", "🍰", "🎂", "🍪", "🍫", "🍬", "🍩", "☕️", "🫖", "🍵", "🧃", "🥤", "🍺", "🍷", "🍸"]),
        ("Activities", "gamecontroller", ["⚽️", "🏀", "🏈", "⚾️", "🎾", "🏐", "🏆", "🥇", "🏅", "🎯", "🎮", "🎲", "🧩", "🎨", "🎭", "🎬", "🎤", "🎧", "🎼", "🎵", "🎹", "🥁", "🎸", "📷", "🎥", "✈️", "🚀", "🛸", "🚲", "🏕️", "🏖️", "🗺️"]),
        ("Objects", "lightbulb", ["⌚️", "📱", "💻", "⌨️", "🖥️", "🖨️", "💡", "🔦", "📚", "📖", "📝", "📌", "📍", "📎", "🔗", "📁", "📂", "🗂️", "📅", "📆", "🗓️", "✏️", "🖊️", "🖋️", "✂️", "📏", "🔒", "🔑", "🔨", "🛠️", "⚙️", "🧰", "🧲", "🧪", "💊", "💰", "💳", "🎁", "🎈", "🪄", "🧸", "🛋️", "🛏️", "🚪", "🪴"]),
        ("Symbols", "number", ["✅", "☑️", "✔️", "❌", "❎", "➕", "➖", "➗", "✖️", "‼️", "⁉️", "❓", "❗️", "〽️", "⚠️", "🚫", "♻️", "🔱", "📛", "🔰", "⭕️", "🛑", "💯", "💢", "♠️", "♥️", "♦️", "♣️", "🔔", "🔕", "🔇", "🔊", "📶", "♻️", "⚜️", "🔆", "🔅"])
    ]

    private var shownEmojis: [String] {
        let emojis = categories.first(where: { $0.name == category })?.emojis ?? []
        guard !query.isEmpty else { return emojis }
        return categories.flatMap(\.emojis).filter { $0.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Choose an icon")
                    .font(.headline)
                Spacer()
                Button("Remove") { onSelect(nil) }
                    .disabled(selectedIcon == nil)
            }
            .padding()

            TextField("Search emoji", text: $query)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal)
                .padding(.bottom, 10)

            HStack(spacing: 3) {
                ForEach(categories, id: \.name) { item in
                    Button {
                        category = item.name
                        query = ""
                    } label: {
                        Image(systemName: item.icon)
                            .frame(width: 28, height: 26)
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(category == item.name ? Color.accentColor : .secondary)
                    .help(item.name)
                }
            }
            .padding(.horizontal)
            .padding(.bottom, 8)

            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(34)), count: 8), spacing: 4) {
                    ForEach(shownEmojis, id: \.self) { emoji in
                        Button { onSelect(emoji) } label: {
                            Text(emoji)
                                .font(.system(size: 22))
                                .frame(width: 34, height: 34)
                                .background(selectedIcon == emoji ? Color.accentColor.opacity(0.2) : .clear, in: RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding()
            }
        }
        .frame(width: 340, height: 410)
    }
}

private extension Collection {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private struct ColumnsView<Content: View>: View {
    @Binding var block: Block
    @ViewBuilder let content: (Block) -> Content
    @State private var viewport: CGFloat = 0
    @GestureState private var resize: Resize?

    private struct Resize {
        let index: Int
        let delta: CGFloat
    }

    private let gutter: CGFloat = 14
    private let minimum: CGFloat = 150

    var body: some View {
        let columns = block.children
        let gutters = gutter * CGFloat(max(0, columns.count - 1))
        let smallest = columns.compactMap(\.columnWidth).min() ?? 1
        let width = max(viewport - gutters, 200 * CGFloat(columns.count), minimum / smallest)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(Array(columns.enumerated()), id: \.element.id) { index, column in
                    let change = resize.map { adjustment($0, for: index, width: width) } ?? 0
                    content(column)
                        .frame(width: width * (column.columnWidth ?? 0) + change, alignment: .topLeading)
                        .clipped()
                    if index + 1 < columns.count {
                        Rectangle()
                            .fill(Color.secondary.opacity(resize?.index == index ? 0.8 : 0.35))
                            .frame(width: 2)
                            .frame(width: gutter)
                            .frame(maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
                                .updating($resize) { drag, state, _ in
                                    state = Resize(index: index, delta: drag.translation.width)
                                }
                                .onEnded { drag in
                                    let change = adjustment(Resize(index: index, delta: drag.translation.width),
                                                            for: index, width: width) / width
                                    var updated = block
                                    updated.children[index].columnWidth = (columns[index].columnWidth ?? 0) + change
                                    updated.children[index + 1].columnWidth = (columns[index + 1].columnWidth ?? 0) - change
                                    block = updated
                                })
                            .help("Drag to resize columns")
                            .accessibilityLabel("Resize columns")
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { viewport = $0 }
    }

    private func adjustment(_ drag: Resize, for index: Int, width: CGFloat) -> CGFloat {
        guard index == drag.index || index == drag.index + 1 else { return 0 }
        let left = width * (block.children[drag.index].columnWidth ?? 0)
        let right = width * (block.children[drag.index + 1].columnWidth ?? 0)
        let delta = min(max(drag.delta, minimum - left), right - minimum)
        return index == drag.index ? delta : -delta
    }
}
