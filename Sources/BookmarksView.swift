import SwiftUI

/// The bookmarks and their folders, the same as on the Mac: to go to, search,
/// name, move and put in order.
struct BookmarksView: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var store = Bookmarks.shared
    @Environment(\.dismiss) private var done

    /// Opened from a folder on New tab: that folder, Bookmarks behind it.
    @State private var path: [Bookmark.ID]
    @State private var words = ""

    init(browser: Browser) {
        self.browser = browser
        _path = State(initialValue: browser.bookmarkFolder.map { [$0] } ?? [])
        browser.bookmarkFolder = nil
    }

    var body: some View {
        NavigationStack(path: $path) {
            Folder(browser: browser, id: nil, words: words, done: { done() })
                .navigationTitle("Bookmarks")
                .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always))
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .navigationDestination(for: Bookmark.ID.self) { id in
                    Folder(browser: browser, id: id, words: "", done: { done() })
                        .navigationTitle(Bookmarks.flat(store.roots).first { $0.id == id }?.title ?? "")
                }
        }
        .tint(Palette.ink)
        // Deleted on the Mac while it was open here: back out of it.
        .onChange(of: store.roots) { _, roots in
            let known = Set(Bookmarks.flat(roots).map(\.id))
            if let gone = path.firstIndex(where: { !known.contains($0) }) { path.removeSubrange(gone...) }
        }
    }

    private struct Folder: View {
        @ObservedObject var browser: Browser
        /// Nil for the top level.
        let id: Bookmark.ID?
        /// Looked for in every folder; empty shows what is in this one.
        let words: String
        let done: () -> Void

        @ObservedObject private var store = Bookmarks.shared
        @State private var editing: BookmarkEditor.Subject?
        /// A folder with something in it, asked about before it goes.
        @State private var doomed: Bookmark?

        private var searching: Bool { !words.trimmingCharacters(in: .whitespaces).isEmpty }
        private var nodes: [Bookmark] {
            if searching { return Bookmarks.matching(words, in: store.roots) }
            guard let id else { return store.roots }
            return Bookmarks.flat(store.roots).first { $0.id == id }?.children ?? []
        }

        var body: some View {
            let nodes = nodes
            List {
                if nodes.isEmpty, !searching {
                    Group {
                        if id != nil {
                            Text("Nothing in this folder yet.")
                        } else {
                            Text(Prefs.shared.sync
                                 ? "No bookmarks yet. Add the page you're on; the ones you keep in Lun on your Mac show here too."
                                 : "No bookmarks yet. Add the page you're on, or turn on sync to bring your Mac's.")
                        }
                    }
                    .foregroundStyle(Palette.muted)
                }
                ForEach(nodes) { node in
                    row(node).contextMenu {
                        Button { editing = .init(node: node) } label: { Label("Edit…", systemImage: "pencil") }
                        if let url = node.url.flatMap(URL.init(string:)) {
                            Button { UIPasteboard.general.url = url } label: { Label("Copy Link", systemImage: "link") }
                        }
                        Button(role: .destructive) { remove(node) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
                .onDelete { offsets in
                    for node in offsets.map({ nodes[$0] }) { remove(node) }
                }
                .onMove(perform: searching ? nil : { store.reorder(in: id, from: $0, to: $1) })
            }
            .overlay { if nodes.isEmpty, searching { ContentUnavailableView.search(text: words) } }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done() } }
                ToolbarItemGroup(placement: .bottomBar) {
                    if let tab = browser.active, let url = tab.address, !tab.isPrivate, !store.contains(url) {
                        Button {
                            Feel.tick()
                            store.add(Bookmark(title: tab.title.isEmpty ? Address.pretty(url) : tab.title, url: url.absoluteString), to: id)
                        } label: {
                            Label("Add this page", systemImage: "plus")
                                .labelStyle(.titleAndIcon)
                        }
                    }
                    Spacer()
                    Button { editing = .init(folderIn: id) } label: { Label("New Folder", systemImage: "folder.badge.plus") }
                    if !nodes.isEmpty, !searching { EditButton() }
                }
            }
            .sheet(item: $editing) { BookmarkEditor(subject: $0) }
            .confirmationDialog(
                "Delete this folder and everything in it?",
                isPresented: Binding(get: { doomed != nil }, set: { if !$0 { doomed = nil } }),
                titleVisibility: .visible, presenting: doomed
            ) { node in
                Button("Delete", role: .destructive) { store.remove(node.id) }
            }
        }

        private func remove(_ node: Bookmark) {
            if node.children?.isEmpty == false { doomed = node } else { store.remove(node.id) }
        }

        @ViewBuilder private func row(_ node: Bookmark) -> some View {
            if node.isFolder {
                NavigationLink(value: node.id) {
                    // Its name where the sites' names are.
                    HStack(spacing: 12) {
                        Image(systemName: "folder")
                            .font(.scaled(17))
                            .frame(width: 24, height: 24)
                        Text(node.title).font(.scaled(15)).lineLimit(1)
                    }
                }
            } else {
                Button {
                    Feel.tick()
                    if let url = node.url.flatMap(URL.init(string:)) { browser.open(url) }
                    done()
                } label: {
                    HStack(spacing: 12) {
                        SiteIcon(url: node.url.flatMap(URL.init(string:)), size: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(node.title).font(.scaled(15)).foregroundStyle(Palette.ink).lineLimit(1)
                            if let url = node.url.flatMap(URL.init(string:)) {
                                Text(Address.host(url)).font(.scaled(12.5)).foregroundStyle(Palette.muted)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// One bookmark's name, address and folder, or a new folder's.
struct BookmarkEditor: View {
    struct Subject: Identifiable {
        let id: Bookmark.ID
        /// Nil for a folder being made.
        let node: Bookmark?
        let folder: Bookmark.ID?

        @MainActor init(node: Bookmark) {
            id = node.id
            self.node = node
            folder = Bookmarks.parent(of: node.id, in: Bookmarks.shared.roots)
        }

        init(folderIn folder: Bookmark.ID?) {
            id = UUID()
            node = nil
            self.folder = folder
        }
    }

    let subject: Subject
    @ObservedObject private var store = Bookmarks.shared
    @Environment(\.dismiss) private var done
    @FocusState private var naming: Bool
    @State private var title: String
    @State private var address: String
    @State private var folder: Bookmark.ID?

    init(subject: Subject) {
        self.subject = subject
        _title = State(initialValue: subject.node?.title ?? "")
        _address = State(initialValue: subject.node?.url ?? "")
        _folder = State(initialValue: subject.folder)
    }

    private var isFolder: Bool { subject.node?.isFolder ?? true }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The address to keep, nil when what's typed isn't one. Left as it was,
    /// it stays as the Mac wrote it, whatever it is.
    static func address(_ typed: String, was: String?) -> String? {
        typed == was ? was : Address.url(from: typed)?.absoluteString
    }

    private var ready: Bool {
        !name.isEmpty && (isFolder || Self.address(address, was: subject.node?.url) != nil)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $title)
                        .focused($naming)
                    if !isFolder {
                        TextField("Address", text: $address)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                }
                Picker("Folder", selection: $folder) {
                    Text("Bookmarks").tag(Bookmark.ID?.none)
                    ForEach(Bookmarks.folders(in: store.roots, but: subject.id), id: \.node.id) { entry in
                        Text(String(repeating: "    ", count: entry.depth + 1) + entry.node.title)
                            .tag(Bookmark.ID?.some(entry.node.id))
                    }
                }
                .pickerStyle(.inline)
            }
            .navigationTitle(subject.node == nil ? "New Folder" : isFolder ? "Edit Folder" : "Edit Bookmark")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { done() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(!ready) }
            }
            .onAppear { if subject.node == nil { naming = true } }
        }
        .tint(Palette.ink)
    }

    private func save() {
        if let node = subject.node {
            store.edit(node.id, title: name, url: Self.address(address, was: node.url))
            store.move(node.id, to: folder)
        } else {
            store.add(Bookmark(title: name, url: nil, children: []), to: folder)
        }
        Feel.tick()
        done()
    }
}
