import CloudKit
import XCTest
@testable import Lun

// iCloud and an iPhone, played: Sync runs whole over these, and CloudKit is
// never reached.

/// iCloud played by a folder two devices share: a record saved is a file, a
/// fetch reads the files another device wrote. The Mac's
/// ICloudFolderEngine (its ICloudStandIn.swift), file for file, so a hidden
/// Mac can stand at the other end (sync_with_mac.py).
@MainActor
final class FolderEngine: SyncEngine {
    private struct Stored: Codable {
        var data: Data
        var at: Date
    }

    weak var owner: Sync?
    let folder: URL
    private var due: [String] = []
    /// Each record as last read or written, so a fetch hands over only
    /// what changed.
    private var seen: [String: Data] = [:]

    init(folder: URL) { self.folder = folder }

    private func file(_ key: String) -> URL { folder.appendingPathComponent(key + ".json") }

    func save(_ keys: [String]) {
        for key in keys where !due.contains(key) { due.append(key) }
    }

    /// As CloudKit: a deletion is taken whatever another device just wrote.
    func delete(_ keys: [String]) {
        for key in keys {
            due.removeAll { $0 == key }
            try? FileManager.default.removeItem(at: file(key))
            seen[key] = nil
        }
    }

    func fetch() async throws {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        var arrivals: [(key: String, data: Data, at: Date, fields: Data?)] = []
        for name in names.sorted() where name.hasSuffix(".json") {
            let key = String(name.dropLast(".json".count))
            guard let raw = try? Data(contentsOf: file(key)), seen[key] != raw,
                  let stored = try? JSONDecoder().decode(Stored.self, from: raw) else { continue }
            seen[key] = raw
            arrivals.append((key, stored.data, stored.at, nil))
        }
        let gone = seen.keys.filter { !names.contains($0 + ".json") }.sorted()
        for key in gone { seen[key] = nil }
        owner?.fetched(arrivals, gone: gone)
    }

    /// Everything due, written; the keys written, in order. A record
    /// another device wrote since this one last read it is not written
    /// over: it is handed back as CloudKit hands back a save it refuses
    /// (serverRecordChanged), and what its owner saves in answer is written
    /// in the same flush, as CKSyncEngine sends it again.
    @discardableResult
    func flush() -> [String] {
        var written: [String] = []
        for _ in 0..<3 where !due.isEmpty {
            let keys = due
            due = []
            for key in keys {
                if let theirs = try? Data(contentsOf: file(key)), seen[key] != theirs,
                   let stored = try? JSONDecoder().decode(Stored.self, from: theirs) {
                    seen[key] = theirs
                    owner?.conflict(key, serverData: stored.data, serverAt: stored.at, fields: nil)
                    continue
                }
                guard let out = owner?.outgoing(key), let raw = try? JSONEncoder().encode(Stored(data: out.data, at: out.at)) else { continue }
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                guard (try? raw.write(to: file(key), options: .atomic)) != nil else { continue }
                seen[key] = raw
                owner?.saved(key, fields: nil, data: out.data)
                written.append(key)
            }
        }
        return written
    }

    func send() async throws { flush() }
    func eraseZone() async throws {}
    func close() {}
}

/// An iPhone's own side: its bookmarks, two settings and no tabs.
@MainActor
final class StandInPhone: SyncSide {
    var marks: [Bookmark]
    var shared = SharedSettings(engine: Engine.standard.rawValue, custom: "", suggest: nil, look: Look.system.rawValue)

    init(_ marks: [Bookmark] = []) { self.marks = marks }

    func openTabs() -> [DeviceTabs.Page] { [] }
    func bookmarks() -> [Bookmark] { marks }
    func adopt(bookmarks: [Bookmark]) { marks = bookmarks }
    func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool { true }
    func settings() -> SharedSettings { shared }
    func adopt(settings: SharedSettings) { shared = settings }
}

@MainActor
final class SyncStandInTests: XCTestCase {
    private func temporary() -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func device(_ phone: StandInPhone, _ folder: URL) -> (sync: Sync, engine: FolderEngine) {
        let engine = FolderEngine(folder: folder)
        let sync = Sync(local: phone, file: temporary(), allowed: { true }) { owner, _ in
            engine.owner = owner
            return engine
        }
        return (sync, engine)
    }

    func testABookmarkAddedOnOnePhoneComesToTheOther() async throws {
        let folder = temporary()
        let one = StandInPhone([Bookmark(title: "A", url: "https://a.example/")]), two = StandInPhone()
        let a = device(one, folder), b = device(two, folder)
        a.sync.start()
        await a.sync.join()
        a.engine.flush()
        b.sync.start()
        await b.sync.join()
        b.engine.flush()
        XCTAssertEqual(two.marks, one.marks)

        two.marks.append(Bookmark(title: "B", url: "https://b.example/"))
        b.sync.putBookmarks(two.marks)
        XCTAssertEqual(b.engine.flush(), ["bookmarks"])
        try await a.engine.fetch()
        XCTAssertEqual(one.marks, two.marks)
        XCTAssertEqual(a.engine.flush().filter { $0.hasPrefix("bookmarks") }, [], "and nothing is sent back")
    }

    /// Off and at once on again: on it is, joined anew, and what was
    /// bookmarked and deleted meanwhile are both here, as when joining.
    func testOffAndAtOnceOnAgainSyncs() async throws {
        let folder = temporary(), kept = Bookmark(title: "A", url: "https://a.example/")
        let phone = StandInPhone([kept]), (sync, engine) = device(phone, folder)
        sync.start()
        await sync.join()
        engine.flush()
        sync.stop()
        XCTAssertFalse(sync.isOn)
        phone.marks = [Bookmark(title: "B", url: "https://b.example/")]
        sync.start()
        XCTAssertTrue(sync.isOn)
        await sync.join()
        XCTAssertEqual(phone.marks.map(\.title), ["A", "B"])
        XCTAssertTrue(engine.flush().contains("bookmarks"))
    }

    /// What the Mac writes in a bookmark that this iPhone doesn't know is
    /// there after the iPhone has renamed it, moved it and cut the list.
    func testAFieldOnlyTheMacKnowsRidesAlong() async throws {
        let phone = StandInPhone(), (sync, engine) = device(phone, temporary())
        let id = UUID(), folder = UUID()
        let theirs = """
        [{"id":"\(folder)","title":"Reading","children":[]},{"id":"\(id)","title":"A","url":"https://a.example/","tint":3}]
        """
        sync.start()
        await sync.join()
        sync.arrived("bookmarks", data: Data(theirs.utf8), at: Date(), fields: nil)
        phone.marks = Bookmarks.moving(id, to: folder, in: Bookmarks.changing(id, in: phone.marks) { $0.title = "Mine" })
        sync.putBookmarks(phone.marks)
        engine.flush()
        let sent = try XCTUnwrap(sync.outgoing("bookmarks")).data
        let list = try XCTUnwrap(JSONSerialization.jsonObject(with: sent) as? [[String: Any]])
        let moved = try XCTUnwrap((list.first?["children"] as? [[String: Any]])?.first)
        XCTAssertEqual(moved["title"] as? String, "Mine")
        XCTAssertEqual(moved["tint"] as? Int, 3)
    }

    func testNothingStartsWhereItIsNotAllowed() {
        let engine = FolderEngine(folder: temporary())
        let sync = Sync(local: StandInPhone(), file: temporary(), allowed: { false }) { _, _ in engine }
        sync.start()
        XCTAssertFalse(sync.isOn)
    }
}
