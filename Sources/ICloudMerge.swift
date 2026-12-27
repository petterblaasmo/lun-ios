import Foundation

// What BookmarkMerge.swift, the Mac's own file, stands on: the few parts of
// the Mac's ICloudMerge (its ICloudSync.swift) that bookmarks need, as they
// are there. BookmarkMerge.swift is the same file in both apps, byte for
// byte: change it there first, then copy it here, with its tests
// (ICloudStaleBookmarksTests.swift). Two devices that merge one list by
// different rules can answer each other for ever.

enum ICloudMerge {
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    static func encode<T: Encodable>(_ value: T) -> Data? { try? encoder.encode(value) }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) -> T? { try? JSONDecoder().decode(type, from: data) }

    /// JSON as both apps compare it: sorted keys, by one writer, so what was
    /// read and what goes up are alike byte for byte when they say the same.
    static func canonical(_ data: Data) -> Data? {
        guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])
    }

    /// The fields of a bookmark this app sets or clears. Any other in a
    /// record is someone else's and rides along untouched (SYNC.md, "Fields
    /// a device doesn't know ride along").
    private static let known: Set<String> = ["id", "title", "url", "children"]

    /// The bookmarks as they go up: this iPhone's own fields as it has
    /// them, laid over the last version written or read. Matched by id,
    /// wherever a bookmark now is in the tree.
    static func outgoing(bookmarks: [Bookmark], over last: Data?) -> Data? {
        guard let data = encode(bookmarks) else { return nil }
        guard let last, let before = try? JSONSerialization.jsonObject(with: last) as? [[String: Any]],
              let mine = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        else { return canonical(data) }
        var old: [String: [String: Any]] = [:]
        func walk(_ nodes: [[String: Any]]) {
            for node in nodes {
                if let id = node["id"] as? String { old[id] = node }
                if let children = node["children"] as? [[String: Any]] { walk(children) }
            }
        }
        walk(before)
        func each(_ nodes: [[String: Any]]) -> [[String: Any]] {
            nodes.map { node in
                var out = node
                for (key, value) in (node["id"] as? String).flatMap({ old[$0] }) ?? [:] where !known.contains(key) { out[key] = value }
                if let children = node["children"] as? [[String: Any]] { out["children"] = each(children) }
                return out
            }
        }
        return (try? JSONSerialization.data(withJSONObject: each(mine), options: [.sortedKeys, .withoutEscapingSlashes])) ?? canonical(data)
    }
}
