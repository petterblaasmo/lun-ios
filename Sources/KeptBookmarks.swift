import Foundation

// The bookmarks as they were before iCloud took some away. Nothing in a list
// from another device says whether what it lacks was deleted there or lost
// (ICloudMerge.isLost guesses, and can guess wrong), so before any go from
// here the whole list is written to a file beside bookmarks.json, in the
// same form, the last five of them kept. As the Mac does (its
// KeptBookmarks.swift), which writes them as web pages instead.

enum KeptBookmarks {
    static let limit = 5
    private static let start = "bookmarks.before-"

    /// The files, newest first.
    static func files(in folder: URL = Store.folder) -> [URL] {
        let found = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        // The time is in the name, and those of one second are numbered.
        func name(_ file: URL) -> String { file.deletingPathExtension().lastPathComponent }
        return found.filter { $0.lastPathComponent.hasPrefix(start) && $0.pathExtension == "json" }
            .sorted { name($0).compare(name($1), options: .numeric) == .orderedDescending }
    }

    /// `bookmarks` in a file, before `losing` go from them; true once they
    /// are safe. No new file when one there has them already: five deleted
    /// one by one on the Mac would push out the one worth having.
    static func keep(_ bookmarks: [Bookmark], losing: [Bookmark], in folder: URL = Store.folder, now: Date = Date()) -> Bool {
        let sites = Set(losing.compactMap(\.url))
        let there = files(in: folder)
        if there.prefix(limit).contains(where: { file in
            guard let data = try? Data(contentsOf: file), let list = ICloudMerge.decode([Bookmark].self, data) else { return false }
            return sites.isSubset(of: addresses(list))
        }) { return true }

        guard let data = try? JSONEncoder().encode(bookmarks) else { return false }
        let stamp = ISO8601DateFormatter().string(from: now).replacingOccurrences(of: ":", with: "-")
        var file = folder.appendingPathComponent("\(start)\(stamp).json"), n = 2
        while FileManager.default.fileExists(atPath: file.path) {
            file = folder.appendingPathComponent("\(start)\(stamp) \(n).json")
            n += 1
        }
        guard (try? data.write(to: file, options: .atomic)) != nil else { return false }
        for old in files(in: folder).filter({ $0.lastPathComponent != file.lastPathComponent }).dropFirst(limit - 1) {
            try? FileManager.default.removeItem(at: old)
        }
        return true
    }

    private static func addresses(_ nodes: [Bookmark]) -> Set<String> {
        nodes.reduce(into: []) { all, node in
            if let url = node.url { all.insert(url) }
            all.formUnion(addresses(node.children ?? []))
        }
    }
}
