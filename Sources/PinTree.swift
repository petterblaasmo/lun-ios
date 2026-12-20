import Foundation

// The Mac's pin folders, as the iPhone reads them: which pins are squares,
// and how the rows sit in folders, worked out with nothing of SwiftUI or
// CloudKit in it. Read-only for now: the iPhone shows the folders the Mac
// made and writes none (SYNC.md, "Pin folders").
//
// Which folder a pin is in is the pin's own (PinDef.folder); the folders
// are in pinfolders.<space>. Only a row (PinDef.listed) goes in one: a
// square stays with the squares whatever its folder says, as on the Mac.

/// A pin folder, as the Mac keeps it in pinfolders.<space> (PinFolders.swift
/// there). Whether it is folded is each device's own, never in the record.
struct PinFolderDef: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    /// The folder that holds this one; nil at the top of the rows.
    var parent: UUID? = nil
    /// A live folder's feed: filled from it on the Mac, never by hand.
    var feed: URL? = nil
    /// The pins of its level drawn above it; nil above every pin.
    var pinsAbove: [UUID]? = nil

    var isLive: Bool { feed != nil }

    private enum Keys: String, CodingKey { case id, name, parent, feed, pinsAbove }

    init(id: UUID, name: String, parent: UUID? = nil, feed: URL? = nil, pinsAbove: [UUID]? = nil) {
        self.id = id
        self.name = name
        self.parent = parent
        self.feed = feed
        self.pinsAbove = pinsAbove
    }

    /// Leniently, as the Mac: a parent, feed or pinsAbove that doesn't
    /// read is none.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        parent = (try? c.decodeIfPresent(UUID.self, forKey: .parent)) ?? nil
        feed = (try? c.decodeIfPresent(URL.self, forKey: .feed)) ?? nil
        pinsAbove = (try? c.decodeIfPresent([UUID].self, forKey: .pinsAbove)) ?? nil
        if pinsAbove?.isEmpty == true { pinsAbove = nil }
    }
}

enum PinTree {
    /// A pin as the tree needs it: its id, whether it is a row, its folder.
    struct Pin: Equatable {
        var id: UUID
        var listed: Bool
        var folder: UUID?
    }

    /// One place among the rows: a pin, a folder with what it holds, or a
    /// live folder, which holds its feed's posts and nothing else.
    indirect enum Node: Equatable, Identifiable {
        case pin(UUID)
        case folder(PinFolderDef, children: [Node])
        case live(PinFolderDef)

        var id: UUID {
            switch self {
            case .pin(let id): id
            case .folder(let folder, _), .live(let folder): folder.id
            }
        }
    }

    /// The pins as drawn: the squares, in their order, then the rows.
    struct Built: Equatable {
        var squares: [UUID]
        var rows: [Node]
    }

    /// The squares and the rows' tree. Squares only (no row, whatever the
    /// folders) gives the squares and no rows, not even an empty folder:
    /// such a space looks as it always has here.
    static func build(pins: [Pin], folders: [PinFolderDef]) -> Built {
        let squares = pins.filter { !$0.listed }.map(\.id)
        let rows = pins.filter(\.listed)
        guard !rows.isEmpty else { return Built(squares: squares, rows: []) }
        let folders = sanitized(folders)
        let homes = Set(folders.filter { !$0.isLive }.map(\.id))
        // A pin whose folder is gone, or is a live one, is at the top.
        let homed = Dictionary(grouping: rows, by: { $0.folder.flatMap { homes.contains($0) ? $0 : nil } })
            .mapValues { $0.map(\.id) }
        let levels = Dictionary(grouping: folders, by: \.parent)
        func walk(_ parent: UUID?) -> [Node] {
            let level = levels[parent] ?? []
            let byID = Dictionary(level.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return interleaved(pins: homed[parent] ?? [], folders: level).compactMap { entry in
                switch entry {
                case .pin(let id):
                    return .pin(id)
                case .folder(let id):
                    guard let folder = byID[id] else { return nil }
                    return folder.isLive ? .live(folder) : .folder(folder, children: walk(folder.id))
                }
            }
        }
        return Built(squares: squares, rows: walk(nil))
    }

    /// The folders as they can be trusted: a parent that is gone, is a
    /// live folder, or would hold the folder itself (a loop) puts it at the
    /// top; a second folder with an id already seen is left out.
    static func sanitized(_ folders: [PinFolderDef]) -> [PinFolderDef] {
        var seen = Set<UUID>()
        var out = folders.filter { seen.insert($0.id).inserted }
        let ids = Set(out.map(\.id))
        let live = Set(out.filter(\.isLive).map(\.id))
        for index in out.indices {
            if let parent = out[index].parent, !ids.contains(parent) || parent == out[index].id || live.contains(parent) {
                out[index].parent = nil
            }
        }
        // Loops: walk up from each; a folder met twice is cut loose there.
        let at = Dictionary(out.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in out.indices {
            var visited: Set<UUID> = [out[index].id]
            var current = out[index].parent
            while let id = current, let found = at[id] {
                guard visited.insert(id).inserted else { out[index].parent = nil; break }
                current = out[found].parent
            }
        }
        return out
    }

    /// One place in a level, before it is filled in.
    enum Entry: Equatable {
        case pin(UUID)
        case folder(UUID)
    }

    /// A level's pins, in their order, and its folders, in theirs, as one
    /// run: each folder under the last of its pinsAbove still here, and
    /// never above the folder before it (the Mac's rule, #539 there).
    static func interleaved(pins: [UUID], folders: [PinFolderDef]) -> [Entry] {
        var out: [Entry] = []
        var next = 0
        let place = Dictionary(pins.enumerated().map { ($1, $0) }, uniquingKeysWith: { _, last in last })
        for folder in folders {
            let under = (folder.pinsAbove ?? []).compactMap { place[$0] }.max().map { $0 + 1 } ?? 0
            while next < under {
                out.append(.pin(pins[next]))
                next += 1
            }
            out.append(.folder(folder.id))
        }
        out += pins[next...].map { .pin($0) }
        return out
    }

    /// One line of the rows as drawn, and how far in it is (0 at the top).
    struct Line: Equatable, Identifiable {
        enum Kind: Equatable {
            case pin(UUID)
            case folder(PinFolderDef, open: Bool)
            case live(PinFolderDef)
        }

        var kind: Kind
        var depth: Int

        var id: UUID {
            switch kind {
            case .pin(let id): id
            case .folder(let folder, _), .live(let folder): folder.id
            }
        }
    }

    /// The rows from the top, each folder followed by what it holds when it
    /// is open.
    static func lines(_ rows: [Node], open: Set<UUID>) -> [Line] {
        var out: [Line] = []
        func walk(_ nodes: [Node], depth: Int) {
            for node in nodes {
                switch node {
                case .pin(let id):
                    out.append(Line(kind: .pin(id), depth: depth))
                case .live(let folder):
                    out.append(Line(kind: .live(folder), depth: depth))
                case .folder(let folder, let children):
                    let isOpen = open.contains(folder.id)
                    out.append(Line(kind: .folder(folder, open: isOpen), depth: depth))
                    if isOpen { walk(children, depth: depth + 1) }
                }
            }
        }
        walk(rows, depth: 0)
        return out
    }
}
