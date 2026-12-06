import Foundation

@MainActor
@Observable
final class NoteStore {
    private(set) var notes: [Note] = []
    private(set) var folders: [NoteFolder] = []
    var selectedNoteID: String?
    var editorBlocks: [Block] = [Block()]
    private(set) var isLoading = false
    var errorMessage: String?

    private var vault: VaultService?
    private var saveTask: Task<Void, Never>?
    private var loadedFileURL: URL?
    private var loadedFrontmatter: NoteFrontmatter = .empty

    var selectedNote: Note? {
        guard let id = selectedNoteID else { return nil }
        return notes.first { $0.id == id }
    }

    var sidebarNoteParents: [String: String] {
        let identifiedNotes = Dictionary(grouping: notes, by: { $0.frontmatter.pageID })
        var parents: [String: String] = [:]
        for note in notes {
            if let parentID = note.frontmatter.parentPageID,
               let candidates = identifiedNotes[parentID], candidates.count == 1 {
                parents[note.id] = candidates[0].id
            }
        }

        // Keep every page reachable if frontmatter was edited into a cycle.
        var checked: Set<String> = []
        for note in notes {
            var path: Set<String> = []
            var current = note.id
            while !checked.contains(current), let parent = parents[current] {
                guard path.insert(current).inserted else {
                    parents[current] = nil
                    break
                }
                current = parent
            }
            checked.formUnion(path)
        }
        return parents
    }

    func bind(vault: VaultService) {
        self.vault = vault
    }

    func reload() {
        flushSave()
        guard let root = vault?.startAccessingVault() else {
            notes = []
            folders = []
            selectedNoteID = nil
            editorBlocks = [Block()]
            return
        }
        defer { vault?.stopAccessingVault() }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            errorMessage = "Could not read notes in this folder."
            return
        }

        var found: [Note] = []
        var foundFolders: [NoteFolder] = []
        for case let fileURL as URL in enumerator {
            let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isDirectoryKey])
            if values?.isDirectory == true {
                let relativePath = fileURL.path.replacingOccurrences(of: root.path + "/", with: "")
                foundFolders.append(NoteFolder(url: fileURL, relativePath: relativePath))
                continue
            }
            guard fileURL.pathExtension.lowercased() == "md" else { continue }
            let modified = values?.contentModificationDate ?? .distantPast
            let name = fileURL.deletingPathExtension().lastPathComponent
            let document = (try? String(contentsOf: fileURL, encoding: .utf8)).map(MarkdownDocument.parse)
            let title = document?.frontmatter.name ?? Note.title(from: document?.body ?? "", fallback: name)
            found.append(Note(title: title, fileURL: fileURL, modifiedAt: modified, frontmatter: document?.frontmatter ?? .empty))
        }
        found.sort { $0.modifiedAt > $1.modifiedAt }
        notes = found
        folders = foundFolders.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }

        if let selected = selectedNoteID, !notes.contains(where: { $0.id == selected }) {
            selectedNoteID = notes.first?.id
        } else if selectedNoteID == nil {
            selectedNoteID = notes.first?.id
        }
        loadSelectedNoteContent()
    }

    func select(_ note: Note) {
        flushSave()
        selectedNoteID = note.id
        loadSelectedNoteContent()
    }

    func loadReusableBlocks() -> [ReusableBlock]? {
        guard let root = vault?.startAccessingVault() else { return nil }
        defer { vault?.stopAccessingVault() }

        do {
            return try readReusableBlocks(at: reusableBlocksURL(in: root)).sorted {
                $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
        } catch {
            errorMessage = "Could not read reusable blocks. \(error.localizedDescription)"
            return nil
        }
    }

    @discardableResult
    func saveReusableBlock(named name: String, blocks: [Block]) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !blocks.isEmpty, let note = selectedNote,
              let root = vault?.startAccessingVault() else { return false }
        defer { vault?.stopAccessingVault() }

        let url = reusableBlocksURL(in: root)
        do {
            var library = try readReusableBlocks(at: url)
            guard !library.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                errorMessage = "A reusable block named “\(name)” already exists."
                return false
            }

            let storedBlocks = blocks.map { block in
                copyReusableBlock(block, from: note.fileURL, to: url, vault: root)
            }
            library.append(ReusableBlock(name: name, blocks: storedBlocks))
            try JSONEncoder().encode(library).write(to: url, options: .atomic)
            return true
        } catch {
            errorMessage = "Could not save the reusable block. \(error.localizedDescription)"
            return false
        }
    }

    func instantiateReusableBlock(_ reusableBlock: ReusableBlock) -> [Block] {
        guard let note = selectedNote, let root = vault?.rootURL else { return [] }
        let source = reusableBlocksURL(in: root)
        return reusableBlock.blocks.map { copyReusableBlock($0, from: source, to: note.fileURL, vault: root) }
    }

    private func reusableBlocksURL(in root: URL) -> URL {
        root.appendingPathComponent(".poka-reusable-blocks.json", isDirectory: false)
    }

    private func readReusableBlocks(at url: URL) throws -> [ReusableBlock] {
        do {
            return try JSONDecoder().decode([ReusableBlock].self, from: Data(contentsOf: url))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return []
        }
    }

    private func copyReusableBlock(_ block: Block, from source: URL, to destination: URL, vault: URL) -> Block {
        var text = block.text
        // Poka's media paths are relative to the containing file, including inside nested blocks.
        if block.kind == .paragraph {
            text = NoteMedia.rebaseLinks(in: text, from: source, to: destination, vault: vault)
        }
        let children = block.children.map { copyReusableBlock($0, from: source, to: destination, vault: vault) }
        var copy = Block(kind: block.kind, text: text, children: children)
        copy.linkedPageID = block.linkedPageID
        copy.tableRows = block.tableRows
        copy.kanban = block.kanban
        copy.columnWidth = block.columnWidth
        return copy
    }

    func createNote(in folder: URL? = nil) {
        guard let root = vault?.startAccessingVault() else { return }
        defer { vault?.stopAccessingVault() }

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let base = "Note \(formatter.string(from: Date()))"
        let date = Self.metadataDate()
        let frontmatter = NoteFrontmatter.empty.updating(name: base, created: date, updated: date)
        let url = availableNoteURL(in: folder ?? root, named: base)
        let note = Note(title: base, fileURL: url, modifiedAt: Date(), frontmatter: frontmatter)
        do {
            flushSave()
            try writeNewNote(note)
            reload()
            if let created = notes.first(where: { $0.id == note.id }) {
                select(created)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func createSubpage(insertingLink: (Block) -> [Block]?) {
        guard let parent = selectedNote, loadedFileURL?.path == parent.id,
              let root = vault?.startAccessingVault() else { return }
        defer { vault?.stopAccessingVault() }

        let directory = parent.fileURL.deletingLastPathComponent()
        let url = availableNoteURL(in: directory, named: "Untitled")
        let title = url.deletingPathExtension().lastPathComponent
        let pageID = UUID()
        let path = url.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
        var link = Block(kind: .pageLink, text: path)
        link.linkedPageID = pageID
        guard let blocks = insertingLink(link) else { return }

        do {
            let parentID = try ensurePageID(for: parent.id)
            let date = Self.metadataDate()
            let frontmatter = NoteFrontmatter.empty.updating(created: date, updated: date)
                .identifyingPage(as: pageID).updatingParentPage(parentID)
            let page = Note(title: title, fileURL: url, modifiedAt: Date(), frontmatter: frontmatter)
            try writeNewNote(page)
            do {
                try writeEditorBlocks(blocks, to: parent)
            } catch {
                do {
                    try FileManager.default.removeItem(at: url)
                } catch {
                    notes.insert(page, at: 0)
                }
                throw error
            }
            saveTask?.cancel()
            saveTask = nil
            notes.insert(page, at: 0)
            select(page)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func availableNoteURL(in directory: URL, named name: String) -> URL {
        var url = directory.appendingPathComponent("\(name).md", isDirectory: false)
        var index = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(name) \(index).md", isDirectory: false)
            index += 1
        }
        return url
    }

    private func writeNewNote(_ note: Note) throws {
        let body = MarkdownCodec.serialize([Block(kind: .heading1, text: note.title)])
        try note.frontmatter.rendered(with: body).write(to: note.fileURL, atomically: true, encoding: .utf8)
    }

    func createFolder(named name: String, in folder: URL? = nil) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return }
        guard !cleanedName.contains("/"), !cleanedName.contains(":") else {
            errorMessage = "Folder names cannot contain / or :."
            return
        }
        guard let root = vault?.startAccessingVault() else { return }
        defer { vault?.stopAccessingVault() }

        let parent = folder ?? root
        let folderURL = parent.appendingPathComponent(cleanedName, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: false)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func nestNote(id: String, under parent: Note) {
        guard let note = notes.first(where: { $0.id == id }), id != parent.id else { return }
        let parents = sidebarNoteParents
        guard parents[id] != parent.id else { return }
        var ancestor = parents[parent.id]
        while let candidate = ancestor {
            guard candidate != id else {
                errorMessage = "A page can’t be moved under one of its subpages."
                return
            }
            ancestor = parents[candidate]
        }

        guard vault?.startAccessingVault() != nil else { return }
        defer { vault?.stopAccessingVault() }
        do {
            let parentID = try ensurePageID(for: parent.id)
            try updatePageFrontmatter(for: note) { $0.updatingParentPage(parentID) }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func moveNote(id: String, to folder: URL?) {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        guard let root = vault?.startAccessingVault() else { return }
        defer { vault?.stopAccessingVault() }

        let destination = (folder ?? root).appendingPathComponent(note.fileURL.lastPathComponent, isDirectory: false)
        if destination.path == note.id {
            guard note.frontmatter.parentPageID != nil else { return }
            do {
                try updatePageFrontmatter(for: note) { $0.updatingParentPage(nil) }
            } catch {
                errorMessage = error.localizedDescription
            }
            return
        }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            errorMessage = "A note named \(note.fileURL.lastPathComponent) already exists in this folder."
            return
        }

        do {
            flushSave()
            let original = try String(contentsOf: note.fileURL, encoding: .utf8)
            var updated = NoteMedia.rebaseLinks(in: original, from: note.fileURL, to: destination, vault: root)
            let document = MarkdownDocument.parse(updated)
            if document.frontmatter.parentPageID != nil {
                updated = document.frontmatter.updatingParentPage(nil).rendered(with: document.body)
            }
            try FileManager.default.moveItem(at: note.fileURL, to: destination)
            if updated != original {
                do {
                    try updated.write(to: destination, atomically: true, encoding: .utf8)
                } catch {
                    try FileManager.default.moveItem(at: destination, to: note.fileURL)
                    throw error
                }
            }
            reload()
            if let moved = notes.first(where: { $0.fileURL == destination }) {
                select(moved)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func ensurePageID(for noteID: String) throws -> UUID {
        guard let note = notes.first(where: { $0.id == noteID }) else { throw CocoaError(.fileNoSuchFile) }
        if let id = note.frontmatter.pageID,
           !notes.contains(where: { $0.id != noteID && $0.frontmatter.pageID == id }) {
            return id
        }

        let id = UUID()
        try updatePageFrontmatter(for: note) { $0.identifyingPage(as: id) }
        return id
    }

    private func updatePageFrontmatter(for note: Note, _ update: (NoteFrontmatter) -> NoteFrontmatter) throws {
        let source = try String(contentsOf: note.fileURL, encoding: .utf8)
        let document = MarkdownDocument.parse(source)
        let frontmatter = update(document.frontmatter)
        try frontmatter.rendered(with: document.body).write(to: note.fileURL, atomically: true, encoding: .utf8)
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index].frontmatter = frontmatter
        }
        if loadedFileURL?.path == note.id {
            loadedFrontmatter = frontmatter
        }
    }

    func renameFolder(at folder: URL, to name: String) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return }
        guard !cleanedName.contains("/"), !cleanedName.contains(":") else {
            errorMessage = "Folder names cannot contain / or :."
            return
        }
        guard vault?.startAccessingVault() != nil else { return }
        defer { vault?.stopAccessingVault() }

        let destination = folder.deletingLastPathComponent().appendingPathComponent(cleanedName, isDirectory: true)
        guard destination != folder else { return }
        guard !FileManager.default.fileExists(atPath: destination.path) else {
            errorMessage = "A folder named \(cleanedName) already exists here."
            return
        }

        do {
            flushSave()
            try FileManager.default.moveItem(at: folder, to: destination)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func renameNote(_ note: Note, to name: String) {
        let cleanedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else { return }
        guard !cleanedName.contains("/"), !cleanedName.contains(":") else {
            errorMessage = "Note names cannot contain / or :."
            return
        }
        guard vault?.startAccessingVault() != nil else { return }
        defer { vault?.stopAccessingVault() }

        let destination = note.fileURL
            .deletingLastPathComponent()
            .appendingPathComponent(cleanedName)
            .appendingPathExtension("md")
        guard destination == note.fileURL || !FileManager.default.fileExists(atPath: destination.path) else {
            errorMessage = "A note named \(cleanedName) already exists in this folder."
            return
        }

        do {
            flushSave()
            let source = try String(contentsOf: note.fileURL, encoding: .utf8)
            let document = MarkdownDocument.parse(source)
            let updatedBody = Self.updatingDocumentTitle(in: document.body, to: cleanedName)
            let updatedFrontmatter = document.frontmatter.updating(name: cleanedName, updated: Self.metadataDate())
            try updatedFrontmatter.rendered(with: updatedBody).write(to: note.fileURL, atomically: true, encoding: .utf8)
            if destination != note.fileURL {
                try FileManager.default.moveItem(at: note.fileURL, to: destination)
            }
            selectedNoteID = nil
            reload()
            if let renamed = notes.first(where: { $0.fileURL == destination }) {
                select(renamed)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteNote(_ note: Note) throws {
        guard notes.contains(where: { $0.id == note.id }) else { return }
        try deleteItem(at: note.fileURL, includingDescendants: false)
    }

    func deleteFolder(_ folder: NoteFolder) throws {
        guard folders.contains(where: { $0.id == folder.id }) else { return }
        try deleteItem(at: folder.url, includingDescendants: true)
    }

    private func deleteItem(at url: URL, includingDescendants: Bool) throws {
        guard vault?.startAccessingVault() != nil else { throw CocoaError(.fileWriteNoPermission) }
        defer { vault?.stopAccessingVault() }

        let targetPath = url.path
        func matches(_ candidate: URL) -> Bool {
            let path = candidate.path
            return path == targetPath || (includingDescendants && path.hasPrefix(targetPath + "/"))
        }

        let deletesSelectedNote = selectedNote.map { matches($0.fileURL) } ?? false
        let deletesLoadedNote = loadedFileURL.map(matches) ?? false
        try FileManager.default.removeItem(at: url)

        notes.removeAll { matches($0.fileURL) }
        if includingDescendants {
            folders.removeAll { matches($0.url) }
        }

        if deletesLoadedNote {
            saveTask?.cancel()
            saveTask = nil
            editorBlocks = [Block()]
            loadedFileURL = nil
            loadedFrontmatter = .empty
        }
        if deletesSelectedNote {
            selectedNoteID = notes.first?.id
        }
        if deletesLoadedNote || deletesSelectedNote {
            loadSelectedNoteContent()
        }
    }

    func commitEditorBlocks(_ blocks: [Block]) {
        editorBlocks = blocks
        scheduleSave()
    }

    func setSelectedNoteIcon(_ icon: String?) {
        guard let note = selectedNote, loadedFileURL == note.fileURL else { return }

        saveTask?.cancel()
        let frontmatter = loadedFrontmatter.updatingIcon(icon)
        loadedFrontmatter = frontmatter
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index].frontmatter = frontmatter
        }
        saveEditorIfNeeded()
    }

    private func loadSelectedNoteContent() {
        guard let note = selectedNote else {
            editorBlocks = [Block()]
            loadedFileURL = nil
            loadedFrontmatter = .empty
            return
        }
        guard vault?.startAccessingVault() != nil else { return }
        defer { vault?.stopAccessingVault() }

        do {
            let text = try String(contentsOf: note.fileURL, encoding: .utf8)
            let document = MarkdownDocument.parse(text)
            editorBlocks = MarkdownCodec.parse(document.body)
            loadedFileURL = note.fileURL
            loadedFrontmatter = document.frontmatter
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            saveEditorIfNeeded()
        }
    }

    private func flushSave() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveEditorIfNeeded()
    }

    private func saveEditorIfNeeded() {
        saveTask = nil
        guard let fileURL = loadedFileURL, let note = notes.first(where: { $0.id == fileURL.path }) else { return }
        guard vault?.startAccessingVault() != nil else { return }
        defer { vault?.stopAccessingVault() }

        do {
            try writeEditorBlocks(editorBlocks, to: note)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func writeEditorBlocks(_ blocks: [Block], to note: Note) throws {
        let markdown = MarkdownCodec.serialize(blocks)
        let frontmatter = loadedFrontmatter.updating(updated: Self.metadataDate())
        try frontmatter.rendered(with: markdown).write(to: note.fileURL, atomically: true, encoding: .utf8)
        let filename = note.fileURL.deletingPathExtension().lastPathComponent
        let title = frontmatter.name ?? Note.title(from: markdown, fallback: filename)
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            notes[index].title = title
            notes[index].modifiedAt = Date()
            notes[index].frontmatter = frontmatter
        }
        loadedFrontmatter = frontmatter
    }

    private static func metadataDate() -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date())
    }

    private static func updatingDocumentTitle(in body: String, to title: String) -> String {
        var lines = body.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)

        if let index = lines.firstIndex(where: { $0.hasPrefix("# ") }) {
            lines[index] = "# \(title)"
        } else {
            lines.insert("# \(title)", at: 0)
        }
        return lines.joined(separator: "\n")
    }
}
