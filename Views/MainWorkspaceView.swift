import SwiftUI
import UniformTypeIdentifiers

struct MainWorkspaceView: View {
    @Environment(VaultService.self) private var vault
    @Bindable var noteStore: NoteStore

    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var isCreatingFolder = false
    @State private var newFolderName = ""
    @State private var selectedFolderURL: URL?
    @State private var folderToRename: NoteFolder?
    @State private var renamedFolderName = ""
    @State private var noteToRename: Note?
    @State private var renamedNoteName = ""
    @State private var itemToDelete: SidebarDeletion?
    @State private var workspaceError: String?

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            List(selection: $noteStore.selectedNoteID) {
                sidebarRows
            }
            .navigationTitle(vaultTitle)
            .contextMenu {
                Button {
                    noteStore.createNote(in: selectedFolderURL)
                } label: {
                    Label("New Note", systemImage: "square.and.pencil")
                }
                Button {
                    newFolderName = ""
                    isCreatingFolder = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
            }
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        noteStore.createNote(in: selectedFolderURL)
                    } label: {
                        Label("New note", systemImage: "square.and.pencil")
                    }
                    Button {
                        newFolderName = ""
                        isCreatingFolder = true
                    } label: {
                        Label("New folder", systemImage: "folder.badge.plus")
                    }
                    Button {
                        noteStore.reload()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    Button(role: .destructive) {
                        if let note = noteStore.selectedNote {
                            itemToDelete = .note(note)
                        }
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                    .disabled(noteStore.selectedNote == nil)
                }
            }
            .onChange(of: noteStore.selectedNoteID) { _, newID in
                guard let id = newID, let note = noteStore.notes.first(where: { $0.id == id }) else { return }
                selectedFolderURL = note.fileURL.deletingLastPathComponent()
                noteStore.select(note)
            }
            .alert("New Folder", isPresented: $isCreatingFolder) {
                TextField("Folder name", text: $newFolderName)
                Button("Create") {
                    noteStore.createFolder(named: newFolderName, in: selectedFolderURL)
                    newFolderName = ""
                }
                Button("Cancel", role: .cancel) {
                    newFolderName = ""
                }
            } message: {
                Text("The folder will be created in the selected folder.")
            }
            .alert("Rename Folder", isPresented: Binding(
                get: { folderToRename != nil },
                set: { if !$0 { folderToRename = nil } }
            )) {
                TextField("Folder name", text: $renamedFolderName)
                Button("Rename") {
                    if let folder = folderToRename {
                        noteStore.renameFolder(at: folder.url, to: renamedFolderName)
                    }
                    folderToRename = nil
                }
                Button("Cancel", role: .cancel) {
                    folderToRename = nil
                }
            }
            .alert("Rename Note", isPresented: Binding(
                get: { noteToRename != nil },
                set: { if !$0 { noteToRename = nil } }
            )) {
                TextField("Note name", text: $renamedNoteName)
                Button("Rename") {
                    if let note = noteToRename {
                        noteStore.renameNote(note, to: renamedNoteName)
                    }
                    noteToRename = nil
                }
                Button("Cancel", role: .cancel) {
                    noteToRename = nil
                }
            }
            .alert("Delete \(itemToDelete?.kind ?? "Item")?", isPresented: Binding(
                get: { itemToDelete != nil },
                set: { if !$0 { itemToDelete = nil } }
            ), presenting: itemToDelete) { item in
                Button("Delete", role: .destructive) { delete(item) }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text(item.confirmationMessage)
            }
        } detail: {
            if noteStore.selectedNote != nil {
                NoteEditorView(noteStore: noteStore)
            } else {
                ContentUnavailableView(
                    "No note selected",
                    systemImage: "doc.text",
                    description: Text("Create a note or pick one from the sidebar.")
                )
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu {
                    if let path = vault.displayPath {
                        Text(path)
                            .font(.caption)
                    }
                    Button("Open different folder…") {
                        vault.clearVault()
                    }
                    Divider()
                    Button("Reveal vault in Finder") {
                        revealVaultInFinder()
                    }
                } label: {
                    Label("Vault", systemImage: "folder")
                }
            }
        }
        .overlay {
            if noteStore.isLoading {
                ProgressView()
            }
        }
        .alert("Could Not Update Vault", isPresented: Binding(
            get: { workspaceError != nil },
            set: { if !$0 { workspaceError = nil } }
        ), presenting: workspaceError) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error)
        }
        .onChange(of: noteStore.errorMessage) { _, error in
            if let error {
                workspaceError = error
                noteStore.errorMessage = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pokaCreateNote)) { _ in
            noteStore.createNote(in: selectedFolderURL)
        }
    }

    @ViewBuilder
    private var sidebarRows: some View {
        let notesByFolder = sidebarNotesByFolder
        Label(vaultTitle, systemImage: "externaldrive")
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(selectedFolderURL == nil ? Color.accentColor.opacity(0.16) : .clear)
            .onTapGesture {
                selectedFolderURL = nil
                noteStore.selectedNoteID = nil
            }
            .modifier(SidebarNoteDrop(store: noteStore, destination: .folder(nil)))
            .help("Drop a note here to move it to the top level")

        ForEach(folders(in: vault.rootURL, notesByFolder: notesByFolder)) { node in
            FolderTreeRow(
                node: node,
                noteStore: noteStore,
                selectedFolderURL: $selectedFolderURL,
                isCreatingFolder: $isCreatingFolder,
                newFolderName: $newFolderName,
                folderToRename: $folderToRename,
                renamedFolderName: $renamedFolderName,
                onRenameNote: beginRenaming,
                onDelete: beginDeleting
            )
        }
        ForEach(notesByFolder[vault.rootURL?.path ?? ""] ?? []) { row in
            NoteSidebarRow(
                row: row,
                noteStore: noteStore,
                onRename: beginRenaming,
                onDelete: beginDeleting
            )
        }
    }

    private var vaultTitle: String {
        guard let path = vault.displayPath else { return "Notes" }
        return (path as NSString).lastPathComponent
    }

    private var sidebarNotesByFolder: [String: [SidebarNote]] {
        let parents = noteStore.sidebarNoteParents
        let groups = Dictionary(grouping: noteStore.notes, by: { parents[$0.id] })
        func append(_ note: Note, depth: Int, to rows: inout [SidebarNote]) {
            rows.append(SidebarNote(note: note, depth: depth))
            for child in groups[note.id] ?? [] {
                append(child, depth: depth + 1, to: &rows)
            }
        }

        var rowsByFolder: [String: [SidebarNote]] = [:]
        for note in groups[nil] ?? [] {
            let folderPath = note.fileURL.deletingLastPathComponent().path
            append(note, depth: 0, to: &rowsByFolder[folderPath, default: []])
        }
        return rowsByFolder
    }

    private func folders(in parent: URL?, notesByFolder: [String: [SidebarNote]]) -> [FolderTreeNode] {
        noteStore.folders
            .filter { $0.url.deletingLastPathComponent().path == parent?.path }
            .map { folder in
                FolderTreeNode(
                    folder: folder,
                    children: folders(in: folder.url, notesByFolder: notesByFolder),
                    notes: notesByFolder[folder.url.path] ?? []
                )
            }
    }

    private func beginRenaming(_ note: Note) {
        noteToRename = note
        renamedNoteName = note.title
    }

    private func beginDeleting(_ item: SidebarDeletion) {
        itemToDelete = item
    }

    private func delete(_ item: SidebarDeletion) {
        do {
            switch item {
            case .note(let note):
                try noteStore.deleteNote(note)
            case .folder(let folder):
                try noteStore.deleteFolder(folder)
                if let selectedFolderURL, selectedFolderURL != vault.rootURL,
                   !noteStore.folders.contains(where: { $0.url == selectedFolderURL }) {
                    self.selectedFolderURL = nil
                }
            }
        } catch {
            workspaceError = error.localizedDescription
        }
    }

    #if os(macOS)
    private func revealVaultInFinder() {
        guard let url = vault.startAccessingVault() else { return }
        defer { vault.stopAccessingVault() }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
    #else
    private func revealVaultInFinder() {}
    #endif
}

private enum SidebarDeletion {
    case note(Note)
    case folder(NoteFolder)

    var kind: String {
        switch self {
        case .note: "Note"
        case .folder: "Folder"
        }
    }

    var confirmationMessage: String {
        switch self {
        case .note(let note):
            "“\(note.title)” will be permanently deleted."
        case .folder(let folder):
            "“\(folder.name)” and all its contents will be permanently deleted."
        }
    }
}

private struct FolderTreeNode: Identifiable {
    let folder: NoteFolder
    let children: [FolderTreeNode]
    let notes: [SidebarNote]

    var id: String { folder.id }
}

private struct FolderTreeRow: View {
    let node: FolderTreeNode
    let noteStore: NoteStore
    @Binding var selectedFolderURL: URL?
    @Binding var isCreatingFolder: Bool
    @Binding var newFolderName: String
    @Binding var folderToRename: NoteFolder?
    @Binding var renamedFolderName: String
    let onRenameNote: (Note) -> Void
    let onDelete: (SidebarDeletion) -> Void

    var body: some View {
        if node.children.isEmpty && node.notes.isEmpty {
            folderLabel
        } else {
            DisclosureGroup {
                ForEach(node.children) { child in
                    FolderTreeRow(
                        node: child,
                        noteStore: noteStore,
                        selectedFolderURL: $selectedFolderURL,
                        isCreatingFolder: $isCreatingFolder,
                        newFolderName: $newFolderName,
                        folderToRename: $folderToRename,
                        renamedFolderName: $renamedFolderName,
                        onRenameNote: onRenameNote,
                        onDelete: onDelete
                    )
                }
                ForEach(node.notes) { row in
                    NoteSidebarRow(
                        row: row,
                        noteStore: noteStore,
                        onRename: onRenameNote,
                        onDelete: onDelete
                    )
                }
            } label: {
                folderLabel
            }
        }
    }

    private var folderLabel: some View {
        Label(node.folder.name, systemImage: "folder")
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .background(selectedFolderURL == node.folder.url ? Color.accentColor.opacity(0.16) : .clear)
            .onTapGesture {
                selectedFolderURL = node.folder.url
                noteStore.selectedNoteID = nil
            }
            .modifier(SidebarNoteDrop(store: noteStore, destination: .folder(node.folder.url)))
            .contextMenu {
                Button {
                    noteStore.createNote(in: node.folder.url)
                } label: {
                    Label("New Note", systemImage: "square.and.pencil")
                }
                Button {
                    selectedFolderURL = node.folder.url
                    newFolderName = ""
                    isCreatingFolder = true
                } label: {
                    Label("New Folder", systemImage: "folder.badge.plus")
                }
                Divider()
                Button("Rename Folder") {
                    folderToRename = node.folder
                    renamedFolderName = node.folder.name
                }
                Divider()
                Button(role: .destructive) {
                    onDelete(.folder(node.folder))
                } label: {
                    Label("Delete Folder", systemImage: "trash")
                }
            }
    }
}

private struct SidebarNote: Identifiable {
    let note: Note
    let depth: Int

    var id: String { note.id }
}

private struct NoteSidebarRow: View {
    let row: SidebarNote
    let noteStore: NoteStore
    let onRename: (Note) -> Void
    let onDelete: (SidebarDeletion) -> Void

    var body: some View {
        let note = row.note
        HStack(spacing: 6) {
            if row.depth > 0 {
                Image(systemName: "circle.fill")
                    .font(.system(size: 4))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Text(note.frontmatter.icon.map { "\($0) \(note.title)" } ?? note.title)
        }
            .padding(.leading, CGFloat(row.depth) * 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tag(note.id)
            .contentShape(Rectangle())
            .onTapGesture {
                noteStore.select(note)
            }
            .onDrag {
                NSItemProvider(object: note.id as NSString)
            }
            .modifier(SidebarNoteDrop(store: noteStore, destination: .note(note)))
            .contextMenu {
                Button("Rename Note") {
                    onRename(note)
                }
                Divider()
                Button(role: .destructive) {
                    onDelete(.note(note))
                } label: {
                    Label("Delete Note", systemImage: "trash")
                }
            }
    }
}

private struct SidebarNoteDrop: ViewModifier {
    enum Destination {
        case folder(URL?)
        case note(Note)
    }

    let store: NoteStore
    let destination: Destination
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .background(isTargeted ? Color.accentColor.opacity(0.2) : .clear)
            .onDrop(of: [.text], isTargeted: $isTargeted, perform: acceptDrop)
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first, provider.canLoadObject(ofClass: NSString.self) else { return false }
        provider.loadObject(ofClass: NSString.self) { identifier, _ in
            guard let identifier = identifier as? NSString else { return }
            let noteID = identifier as String
            Task { @MainActor in
                switch destination {
                case .folder(let folder):
                    store.moveNote(id: noteID, to: folder)
                case .note(let note):
                    store.nestNote(id: noteID, under: note)
                }
            }
        }
        return true
    }
}

#if os(macOS)
import AppKit
#endif
