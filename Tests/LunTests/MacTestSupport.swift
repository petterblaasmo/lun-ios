import CloudKit
import XCTest
@testable import Lun

// The Mac's names for what this iPhone has, so the Mac's tests of its
// bookmark sync (ICloudStaleBookmarksTests.swift) run here as they are, on
// this iPhone's own Sync.

typealias ICloudSync = Sync
typealias ICloudLedger = Sync.Meta
typealias ICloudEngine = SyncEngine
typealias ICloudFolderEngine = FolderEngine

/// The Mac's tests start in a world of their own; these are in one already.
enum TestWorld { static func enter() {} }

extension Bookmark {
    static func site(_ title: String, _ url: URL) -> Bookmark { Bookmark(title: title, url: url.absoluteString) }
    static func folder(_ title: String, _ children: [Bookmark]) -> Bookmark { Bookmark(title: title, url: nil, children: children) }
    var address: URL? { url.flatMap(URL.init(string:)) }
}

extension Bookmarks {
    /// Posted on the Mac as its list changes, and Sync hears it; here
    /// Bookmarks tells Sync itself.
    static let saved = Notification.Name("SearchBookmarksSaved")

    static func urls(_ nodes: [Bookmark]) -> [URL] { flat(nodes).compactMap(\.address) }
}

extension Sync.Meta {
    /// The Mac's own mark for its pin folders.
    var folders: Bool? {
        get { true }
        set {}
    }
}

/// The switch in Settings, one for each Sync made here.
@MainActor
private enum Switches {
    static var of: [ObjectIdentifier: UserDefaults] = [:]
}

extension Sync {
    enum Account { case signedIn, signedOut }

    static let onKey = "icloud.sync"

    convenience init(local: ICloudSyncTests.FakeMac, defaults: UserDefaults, file: URL?, available: Bool,
                     makeEngine: @escaping (Sync, Data?) -> SyncEngine) {
        // No file: nothing is there to read, and nothing can be written.
        self.init(local: local, file: file ?? URL(fileURLWithPath: "/dev/null"),
                  allowed: { available && defaults.bool(forKey: Sync.onKey) },
                  makeEngine: { owner, _ in makeEngine(owner, nil) })
        Switches.of[ObjectIdentifier(self)] = defaults
        NotificationCenter.default.addObserver(forName: Bookmarks.saved, object: nil, queue: nil) { [weak self, weak local] _ in
            MainActor.assumeIsolated {
                guard let self, let local else { return }
                self.putBookmarks(local.marks)
            }
        }
    }

    var ledger: Meta { meta }
    var joined: Bool { meta.joined }

    func turnOn() {
        Switches.of[ObjectIdentifier(self)]?.set(true, forKey: Sync.onKey)
        start()
    }

    func turnOff() {
        Switches.of[ObjectIdentifier(self)]?.set(false, forKey: Sync.onKey)
        stop()
    }

    func publish() { publish(nil) }

    func accountChanged(_ now: Account) { account(signedIn: now == .signedIn) }
}

/// The Mac's stand-ins (its ICloudSyncTests.swift), as much of them as an
/// iPhone has.
@MainActor
enum ICloudSyncTests {
    final class FakeEngine: ICloudEngine {
        weak var sync: ICloudSync?
        /// What iCloud has, handed over on the next fetch.
        var cloud: [(key: String, data: Data, at: Date)] = []
        /// Records another device deleted, told on the next fetch.
        var gone: [String] = []
        var saved: [String] = []
        var deleted: [String] = []
        var fetches = 0

        /// iCloud takes what is sent at once, as it nearly always does.
        /// False: still on its way, or refused, as the test then says.
        var accepts = true
        func save(_ keys: [String]) {
            saved += keys
            if accepts { for key in keys { sync?.saved(key, fields: nil) } }
        }
        func delete(_ keys: [String]) { deleted += keys }
        func fetch() async throws {
            fetches += 1
            let incoming = cloud
            cloud = []
            sync?.fetched(incoming.map { ($0.key, $0.data, $0.at, nil) }, gone: gone)
            gone = []
        }
        func send() async throws {}
        func eraseZone() async throws {}
        func close() {}
    }

    /// This iPhone, under the Mac's name for the one it is run on.
    final class FakeMac: SyncSide {
        var marks: [Bookmark] = []
        var shared = SharedSettings(engine: Engine.standard.rawValue, custom: "", suggest: "", look: Look.system.rawValue)

        func openTabs() -> [DeviceTabs.Page] { [] }
        func bookmarks() -> [Bookmark] { marks }
        func adopt(bookmarks: [Bookmark]) { marks = bookmarks }
        /// The lists kept before sync took something out of them, newest
        /// last, and whether they can be (a full disk).
        var kept: [[Bookmark]] = []
        var keeps = true
        func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool {
            if keeps { kept.append(bookmarks) }
            return keeps
        }
        func settings() -> SharedSettings { shared }
        func adopt(settings: SharedSettings) { shared = settings }
    }
}
