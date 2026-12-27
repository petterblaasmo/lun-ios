import SwiftUI
import CloudKit

// Sync: the same open tabs, pins, bookmarks and a few settings on the
// iPhone and the Mac, through the person's own iCloud. Off until its switch
// is turned on, for now (SyncDefault.asksFirst).
//
// One private CloudKit zone, "Search", in the person's iCloud: no server of
// ours, nothing we can read. Every record is one kind, "Item", named by what
// it holds (see SYNC.md), and what it holds is JSON in an encrypted field,
// end to end. The same shapes as the Mac's own files, so both apps read
// each other without translating.
//
// Each thing is the newest version of it, whole: the latest change wins.
// Not the bookmarks: a list that comes is met with this iPhone's own one by
// one (`receive`), by the Mac's own rules (BookmarkMerge.swift). The first
// time a device joins, its pins and bookmarks are added to what is already
// there rather than written over it.
//
// Two rules keep this iPhone from clearing what the Mac has (SyncRules.swift
// has them whole): an empty list is never where a device starts, and a join
// isn't over for a record until iCloud has taken this device's first write
// of it.
//
// CloudKit itself is in SyncEngine.swift. Nothing here knows it from the
// folder the tests put in its place.

// MARK: - the shapes, the Mac's

/// A pin, as the Mac keeps it (Pins.swift there).
struct PinDef: Codable, Equatable {
    var id: UUID
    var letter: String
    var home: String
    var title: String
    var name: String?
    /// A row rather than a square, and the pin folder that holds it (the
    /// Mac's; see PinTree.swift). Read here, never written: putPins lets
    /// them ride along as they came.
    var listed: Bool? = nil
    var folder: UUID? = nil
}

/// A bookmark or a folder, as the Mac keeps it (Bookmarks.swift there).
struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    /// Nil for a folder.
    var url: String?
    var children: [Bookmark]?

    var isFolder: Bool { url == nil }
}

/// A space, as much of it as the iPhone needs.
struct SpaceInfo: Codable, Equatable, Identifiable {
    var id: UUID
    var name: String
    var icon: String?
}

/// One device's open tabs, private ones never.
struct DeviceTabs: Codable, Equatable {
    struct Page: Codable, Equatable, Hashable {
        var url: String
        var title: String
    }

    var name: String
    var platform: String
    var at: Date
    var tabs: [Page]
}

/// The settings both apps share.
struct SharedSettings: Codable, Equatable {
    var engine: String?
    var custom: String?
    /// A custom engine's suggestions address: https, with %s where the
    /// words go. Nil or empty, and it has none.
    var suggest: String?
    var look: String?
}

// MARK: - the engine

@MainActor
final class Sync: ObservableObject {
    static let shared = Sync(
        local: PhoneSide(),
        file: Store.file("sync.json"),
        // Never with the switch off, whoever asks: Prefs.sync is on only
        // where somebody turned it on (SyncDefault).
        allowed: { Prefs.shared.sync && CloudAccess.granted },
        makeEngine: { CloudKitEngine(owner: $0, state: $1) }
    )

    nonisolated static let containerID = "iCloud.com.lunbrowser.lun"
    /// The Mac's first space, whose pins are the ones there were before spaces.
    static let firstSpace = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!

    /// The other devices' open tabs, by device.
    @Published private(set) var others: [String: DeviceTabs] = [:]
    /// The Mac's spaces, to choose whose pins the iPhone shows.
    @Published private(set) var spaces: [SpaceInfo] = []
    /// What went wrong, said plainly, or nil.
    @Published private(set) var problem: String?
    /// The pin folders of the space whose pins this iPhone shows, as the
    /// Mac keeps them (pinfolders.<space>); none while pins aren't synced.
    @Published private(set) var pinFolders: [PinFolderDef] = []

    /// Personal's browser, set as it opens with its tabs read: the moment
    /// to see a store that came back empty (`recover`), before anything is
    /// touched. Nil while another profile is in front: only Personal
    /// syncs, as on the Mac (see `attach`).
    private(set) weak var browser: Browser? { didSet { recover() } }

    /// Another profile was in front since Personal last was.
    private var away = false

    /// A browser come to the front. Personal's syncs; another's doesn't,
    /// and Personal's tabs keep being the ones this device shows the
    /// others, read from its file. Personal back, its pins are iCloud's as
    /// they are now: any that changed meanwhile were kept, not applied.
    func attach(_ browser: Browser) {
        guard browser.profileID == Profile.personalID else {
            away = true
            self.browser = nil
            return
        }
        let back = away
        away = false
        self.browser = browser
        if back { catchUp(browser) }
    }

    private func catchUp(_ browser: Browser) {
        guard meta.joined, Prefs.shared.syncPins,
              let defs = meta.values["pins.\(pinSpace)"].flatMap({ try? JSONDecoder().decode([PinDef].self, from: $0) })
        else { return }
        browser.adopt(pins: defs)
    }

    private(set) var engine: SyncEngine?
    private let local: SyncSide
    private let file: URL
    private let allowed: () -> Bool
    private let makeEngine: (Sync, CKSyncEngine.State.Serialization?) -> SyncEngine

    /// What is kept between launches: the engine's place, each record's
    /// server fields, when each thing last changed, and its last JSON.
    struct Meta: Codable {
        var state: CKSyncEngine.State.Serialization?
        var fields: [String: Data] = [:]
        var at: [String: Date] = [:]
        var values: [String: Data] = [:]
        var device = UUID().uuidString
        /// The first full fetch is done: from then on, local changes go up.
        var joined = false
        /// Offered, and not yet taken by iCloud: handed to the engine again
        /// at the next launch (`reoffer`), since iOS may end the app before
        /// the engine has sent them or kept that it should. Optional, so a
        /// file from before it still reads.
        var unsent: Set<String>?
        /// Records this device is still joining: its first write of each
        /// (the join's union, or one with nothing read under it) is not yet
        /// taken by iCloud, so another device's version has never met this
        /// one's. One that comes meanwhile is merged, not weighed by its
        /// stamp (`arrived`). Optional, as `unsent`.
        var joining: Set<String>?
        /// The bookmarks as iCloud last had them, by record: each as last
        /// read, or as last taken from here. Never what is still on its way
        /// up. What is missing from a list that comes was deleted there
        /// only if it is in this one (ICloudMerge.merge(bookmarks:)).
        /// Optional, as `unsent` (`bookmarksBase`).
        var bookmarksBase: [String: Data]?
    }
    private(set) var meta = Meta() {
        // Not joined (off, signed out, erased): the next join recovers.
        didSet { if !meta.joined { recovered = false } }
    }

    var deviceID: String { meta.device }
    var isOn: Bool { engine != nil }

    init(local: SyncSide, file: URL, allowed: @escaping () -> Bool,
         makeEngine: @escaping (Sync, CKSyncEngine.State.Serialization?) -> SyncEngine) {
        self.local = local
        self.file = file
        self.allowed = allowed
        self.makeEngine = makeEngine
        if let data = try? Data(contentsOf: file),
           let saved = try? JSONDecoder().decode(Meta.self, from: data) {
            meta = saved
        }
        for (key, data) in meta.values where key.hasPrefix("device.") && key != "device.\(meta.device)" {
            if let tabs = try? JSONDecoder().decode(DeviceTabs.self, from: data) { others[String(key.dropFirst(7))] = tabs }
        }
        if let data = meta.values["spaces"], let list = try? JSONDecoder().decode([SpaceInfo].self, from: data) {
            spaces = list
        }
        showFolders()
    }

    // MARK: on and off

    /// Only where it is allowed, whoever calls (`shared`).
    func start() {
        guard engine == nil, allowed() else { return }
        let engine = makeEngine(self, meta.state)
        self.engine = engine
        recoverBookmarks()
        engine.begin()
        Task.detached { await self.join() }
    }

    /// Off: this device's tabs leave the others, and nothing more goes up.
    func stop() {
        guard let engine else { return }
        let key = "device.\(meta.device)"
        meta.values[key] = nil
        engine.delete([key])
        // Off from now, not from when iCloud has answered: turned on again
        // before that, it stayed off. And what iCloud had says nothing
        // about what it has the next time this is on (`join`).
        self.engine = nil
        others = [:]
        meta.joined = false
        meta.bookmarksBase = nil
        save()
        Task.detached {
            try? await engine.send()
            await engine.close()
        }
    }

    /// Everything Search keeps in iCloud, gone, for every device.
    func erase() {
        guard CloudAccess.granted else { return }
        let engine = self.engine ?? makeEngine(self, meta.state)
        Task.detached {
            try? await engine.eraseZone()
            await MainActor.run {
                self.engine = nil
                self.meta = Meta(device: self.meta.device)
                self.others = [:]
                self.spaces = []
                self.showFolders()
                self.save()
            }
        }
    }

    /// Back in front: anything new from the other devices.
    func refresh() {
        guard let engine else { return }
        if !meta.joined {
            Task.detached { await self.join() }
            return
        }
        Task.detached { try? await engine.fetch() }
    }

    /// The first fetch, then what is here goes up.
    func join() async {
        guard let engine, fetching !== engine else { return }
        fetching = engine
        defer { if fetching === engine { fetching = nil } }
        do {
            try await engine.fetch()
            problem = nil
        } catch {
            // Not joined until a first fetch has gone through: nothing here
            // goes up over what may be there. Tried again on the next refresh.
            problem = Sync.say(error)
            return
        }
        // Turned off meanwhile.
        guard self.engine === engine else { return }
        let first = !meta.joined
        if first {
            // The records it read, and those from the last time sync was
            // on that haven't changed since.
            joinBookmarks()
            meta.bookmarksBase = bookmarksBase()
            meta.joined = true
        }
        save()
        publish(browser, joining: first)
    }

    /// The engine whose first fetch is on its way.
    private weak var fetching: SyncEngine?

    // MARK: what changes here

    /// Everything this device has, offered: only what differs goes up.
    /// Only Personal's tabs and pins: with another profile in front (or
    /// none given), Personal's tabs as last written down, and no pins.
    /// `joining`: the join's own, what was here merged with what iCloud had.
    func publish(_ browser: Browser?, joining: Bool = false) {
        guard meta.joined else { return }
        recover()
        reoffer()
        defer { settle() }
        let personal = browser.flatMap { $0.profileID == Profile.personalID ? $0 : nil }
        // The tabs, not the moment: a device whose tabs haven't changed
        // doesn't write again.
        let tabs = personal?.deviceTabs ?? DeviceTabs.ios(local.openTabs())
        let key = "device.\(meta.device)"
        let last = meta.values[key].flatMap { try? JSONDecoder().decode(DeviceTabs.self, from: $0) }
        if last?.tabs != tabs.tabs || last?.name != tabs.name { put(key, tabs) }
        if Prefs.shared.syncPins, let personal { putPins(personal.pinDefs) }
        send(offer(bookmarks: local.bookmarks(), joining: joining, now: Date()))
        put("settings", local.settings())
    }

    // MARK: nothing is never where a device starts

    /// The store was looked at since joining, for one that came back empty.
    private var recovered = false

    /// A launch, or a join, that finds nothing here where the last record
    /// written or read has something: no pins. The file didn't read, or
    /// came back empty. Nobody removed them (that is seen while Lun runs
    /// and stamped then, and kept at once when Lun is put away: `flush`),
    /// so they come back from that record, as a device joining takes
    /// iCloud's, before anything goes up. Sent instead, the empty list
    /// would be the latest and clear the Mac's (SyncRules).
    private func recover() {
        guard meta.joined, allowed(), !recovered, let browser else { return }
        recovered = true
        let pins = "pins.\(pinSpace)"
        if Prefs.shared.syncPins,
           SyncRules.recovers(mineEmpty: browser.pinDefs.isEmpty, pins, record: meta.values[pins]),
           let defs = meta.values[pins].flatMap({ try? JSONDecoder().decode([PinDef].self, from: $0) }) {
            browser.adopt(pins: defs)
        }
    }

    /// The same for bookmarks, which are one list whichever profile is in
    /// front, and they come back when most of them are missing as well: an
    /// old bookmarks.json put back would go up as the newest list. Fewer
    /// missing are taken for deleted just before Lun ended, and the list as
    /// it was is kept in a file in case they weren't.
    private func recoverBookmarks() {
        guard meta.joined else { return }
        if meta.bookmarksBase == nil {
            meta.bookmarksBase = bookmarksBase()
            save()
        }
        let known = ICloudMerge.bookmarks(in: meta.values), mine = local.bookmarks()
        if mine.isEmpty || ICloudMerge.isLost(known, in: mine) {
            joinBookmarks()
        } else {
            let gone = ICloudMerge.gone(known, from: mine)
            if !gone.isEmpty { _ = local.keep(known, losing: gone) }
        }
    }

    /// What iCloud has, and what only this iPhone has, together.
    private func joinBookmarks() {
        let mine = local.bookmarks()
        let met = ICloudMerge.union(bookmarks: ICloudMerge.bookmarks(in: meta.values), mine)
        if met != mine { local.adopt(bookmarks: met) }
    }

    /// The engine the last run's unsent records were handed to.
    private weak var reoffered: SyncEngine?

    /// What the last run offered and never saw taken (Lun was ended first),
    /// handed to this engine, once: a removal made just before would
    /// otherwise never leave this iPhone.
    private func reoffer() {
        guard let engine, engine !== reoffered else { return }
        reoffered = engine
        let keys = SyncRules.reoffered(meta.unsent ?? [], values: meta.values)
        guard !keys.isEmpty else { return }
        engine.save(keys)
    }

    /// Everything here has been offered: a record whose union added
    /// nothing to the version read has nothing to send, and its join is
    /// over. Not before the first fetch is done, when nothing can go yet.
    private func settle() {
        guard engine != nil, meta.joined, let joining = meta.joining else { return }
        let still = SyncRules.stillJoining(joining, unsent: meta.unsent ?? [])
        guard still != joining else { return }
        meta.joining = still
        save()
    }

    func put<T: Encodable>(_ key: String, _ value: T) {
        guard let data = try? Sync.encoder.encode(value) else { return }
        putData(key, data)
    }

    /// The bookmarks changed here.
    func putBookmarks(_ roots: [Bookmark]) {
        guard engine != nil, meta.joined else { return }
        send(offer(bookmarks: roots, now: Date()))
    }

    /// Owed to iCloud from now on, and handed to the engine.
    private func send(_ due: [String]) {
        guard !due.isEmpty else { return }
        meta.unsent = (meta.unsent ?? []).union(due)
        save()
        engine?.save(due)
    }

    /// The bookmarks, as the records that hold them (BookmarkMerge.swift):
    /// what differs from what was last written or read is stamped and
    /// returned, to go up. Nothing is, while the records together say this
    /// list already, wherever they were cut: two devices that cut a little
    /// differently would otherwise answer each other for ever. `beside`: an
    /// older version, for the fields this iPhone doesn't know of bookmarks
    /// the last one lacks.
    ///
    /// None goes up only over a record this iPhone has read or written. The
    /// stamp is always later than the version it goes over, whatever the
    /// clocks say: a device that takes the latest list whole would
    /// otherwise put its own back.
    private func offer(bookmarks roots: [Bookmark], beside: Data? = nil, joining: Bool = false, now: Date) -> [String] {
        let kept = ICloudMerge.bookmarksParts(meta.values)
        let last = ICloudMerge.joined(kept)
        guard !roots.isEmpty || !kept.isEmpty,
              let whole = ICloudMerge.outgoing(bookmarks: roots, over: ICloudMerge.together(beside, last)),
              whole != last else { return [] }
        // One already cut stays cut while it is past what each part is
        // filled to: not one record here and two there, turn about.
        var parts = ICloudMerge.split(bookmarks: whole, limit: kept.count > 1 ? ICloudMerge.bookmarksBudget : ICloudMerge.bookmarksLimit)
        // A record after the last is emptied, never deleted: iCloud refuses
        // a save over what another device just put there, and not a deletion.
        while parts.count < (kept.keys.compactMap(ICloudMerge.bookmarksPart).max() ?? 1) { parts.append(Data("[]".utf8)) }
        let over = kept.keys.compactMap { meta.at[$0] }.max() ?? .distantPast
        let stamp = max(now, over.addingTimeInterval(1))
        var due: [String] = []
        for (n, data) in parts.enumerated() {
            let key = ICloudMerge.bookmarksKey(n + 1)
            guard meta.values[key] != data else { continue }
            meta.values[key] = data
            meta.at[key] = stamp
            due.append(key)
        }
        // Until iCloud takes it, no other device has seen what this one
        // had (Meta.joining).
        if joining || kept.isEmpty { meta.joining = (meta.joining ?? []).union(due) }
        return due
    }

    /// Pins go up over the last version read, so what the Mac keeps in a
    /// pin that the iPhone doesn't know (its own fields) rides along.
    private func putPins(_ defs: [PinDef]) {
        let key = "pins.\(pinSpace)"
        let last = meta.values[key]
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [[String: Any]] } ?? []
        let merged: [[String: Any]] = defs.map { def in
            var entry = last.first { ($0["id"] as? String)?.uppercased() == def.id.uuidString } ?? [:]
            entry["id"] = def.id.uuidString
            entry["letter"] = def.letter
            entry["home"] = def.home
            // The title it was pinned with stays; a page's title changes
            // as it loads and isn't the pin's.
            if entry["title"] == nil { entry["title"] = def.title }
            entry["name"] = def.name
            return entry
        }
        guard !NSArray(array: merged).isEqual(to: last),
              let data = try? JSONSerialization.data(withJSONObject: merged, options: .sortedKeys)
        else { return }
        putData(key, data)
    }

    private func putData(_ key: String, _ data: Data) {
        // No pins or a new install's settings go only over a record read or
        // written here, so never as where this iPhone starts: with no
        // record there is nothing to say.
        guard engine != nil, meta.joined, meta.values[key] != data,
              SyncRules.sends(key, data, over: meta.values[key]) else { return }
        // A first write: until iCloud takes it, no other device has seen
        // what this one had (Meta.joining).
        if SyncRules.isFirstWrite(key, over: meta.values[key]) {
            meta.joining = (meta.joining ?? []).union([key])
        }
        meta.values[key] = data
        meta.at[key] = Date()
        send([key])
    }

    /// The space whose pins this iPhone shows.
    /// The one chosen if the Mac still has it; else the Mac's first space.
    /// The fixed first-space id only before the Mac's spaces are known: a
    /// Mac whose Personal spaces don't include it (spaces made by an
    /// import) left the iPhone looking for pins that never came, with no
    /// picker to get out when there was one space (27 Nov).
    var pinSpace: UUID {
        Sync.pinSpace(chosen: Prefs.shared.syncSpace.flatMap(UUID.init(uuidString:)), spaces: spaces.map(\.id))
    }

    static func pinSpace(chosen: UUID?, spaces: [UUID]) -> UUID {
        if let chosen, spaces.isEmpty || spaces.contains(chosen) { return chosen }
        return spaces.first ?? firstSpace
    }

    /// Pins from the Mac on or off. Off, the Mac's go from here (they stay
    /// on the Mac); on, the chosen space's come back.
    func syncPins(_ on: Bool) {
        Prefs.shared.syncPins = on
        if on { choose(space: pinSpace) } else { browser?.adopt(pins: []) }
        showFolders()
    }

    /// The chosen space's folders, from what came: kept as it came, every
    /// field, like any record the iPhone doesn't write.
    private func showFolders() {
        let key = "pinfolders.\(pinSpace)"
        let folders = Prefs.shared.syncPins
            ? meta.values[key].flatMap { try? JSONDecoder().decode([PinFolderDef].self, from: $0) } ?? []
            : []
        if folders != pinFolders { pinFolders = folders }
    }

    func choose(space: UUID) {
        Prefs.shared.syncSpace = space.uuidString
        // Its pins, as they are in iCloud, in place of these.
        if let data = meta.values["pins.\(space)"], let defs = try? JSONDecoder().decode([PinDef].self, from: data) {
            browser?.adopt(pins: defs)
        } else {
            browser?.adopt(pins: [])
        }
        showFolders()
    }

    // MARK: what comes in

    /// What one fetch brought, by the engine: the bookmarks' records are one
    /// list and are met as one, or a list newly cut in two would read as
    /// half of it deleted.
    func fetched(_ arrivals: [(key: String, data: Data, at: Date, fields: Data?)], gone: [String]) {
        var marks: [BookmarksChange] = []
        for record in arrivals {
            guard ICloudMerge.bookmarksPart(record.key) != nil else {
                arrived(record.key, data: record.data, at: record.at, fields: record.fields)
                continue
            }
            // A fetch that set out before our last save landed brings the
            // version from before it: what we had just added isn't in it,
            // and nobody deleted it.
            if CloudKitEngine.isOlder(record.fields, than: meta.fields[record.key]) { continue }
            if let fields = record.fields { meta.fields[record.key] = fields }
            marks.append((record.key, record.data, record.at))
        }
        for key in gone {
            if ICloudMerge.bookmarksPart(key) != nil { marks.append((key, nil, .distantPast)) } else { removed(key) }
        }
        receive(bookmarks: marks)
    }

    /// A record of the bookmarks, as it came; no data when it is gone.
    private typealias BookmarksChange = (key: String, data: Data?, at: Date)

    /// The bookmarks as iCloud last had them, as far as this iPhone knows.
    /// With none kept (a file from before it was, or sync turned on again)
    /// it has the records last read or written, but for one still on its
    /// way up: that may hold what iCloud never had, and a list without it
    /// would read as a deletion.
    private func bookmarksBase() -> [String: Data] {
        if let base = meta.bookmarksBase { return base }
        let unsure = (meta.unsent ?? []).union(meta.joining ?? [])
        return ICloudMerge.bookmarksParts(meta.values).filter { !unsure.contains($0.key) }
    }

    /// Bookmarks from another device, fetched or handed back with a
    /// conflict, met with this iPhone's bookmark by bookmark, whichever
    /// list is newer. Ours goes up again when theirs lacked anything.
    ///
    /// Everything is worked out before anything is kept. The list goes to
    /// the disk before what is kept here does (`write`), and iCloud's place
    /// with it: ended halfway, Lun reads the same records again.
    private func receive(bookmarks changes: [BookmarksChange]) {
        guard !changes.isEmpty else { return }
        defer { save() }
        let before = bookmarksBase(), kept = ICloudMerge.bookmarksParts(meta.values)
        var cloud = before
        // Unsure of what iCloud had: in a list cut into several, some of
        // ours may have landed and some not, beside another device's. A
        // bookmark each had cut into the other part is then in none.
        var complete = max(before.count, kept.count) < 2 || before == kept
        var read: [String] = []
        for change in changes {
            if let data = change.data {
                // One this iPhone can't read is left as it is.
                guard ICloudMerge.decode([Bookmark].self, data) != nil, let canonical = ICloudMerge.canonical(data) else {
                    complete = false
                    continue
                }
                cloud[change.key] = canonical
            } else {
                cloud[change.key] = nil
                meta.fields[change.key] = nil
            }
            read.append(change.key)
        }
        guard !read.isEmpty else { return }
        let ourStamp = read.compactMap { meta.at[$0] }.max() ?? .distantPast
        let theirStamp = changes.filter { read.contains($0.key) }.map(\.at).max() ?? .distantPast
        let joining = !(meta.joining ?? []).filter { ICloudMerge.bookmarksPart($0) != nil }.isEmpty

        for key in Set(kept.keys).union(before.keys) where cloud[key] == nil { forget(key) }
        for (key, data) in cloud { meta.values[key] = data }
        for change in changes where change.data != nil && read.contains(change.key) { meta.at[change.key] = change.at }
        meta.bookmarksBase = cloud
        // Before the first fetch is over: kept, merged when it is (`join`).
        // With no record left there is no list to meet: ours goes up as a
        // first one.
        guard meta.joined, !cloud.isEmpty else { return }
        for key in cloud.keys { meta.unsent?.remove(key) }

        if !ICloudMerge.isWhole(cloud) { complete = false }
        let theirs = ICloudMerge.bookmarks(in: cloud), base = ICloudMerge.bookmarks(in: before)
        let mine = local.bookmarks()
        var met: [Bookmark]
        if joining {
            met = ICloudMerge.union(bookmarks: theirs, mine)
        } else {
            // A change here not yet offered is newer than any stamp of ours.
            let offered = ICloudMerge.bookmarks(in: kept) == mine
            let newer = theirStamp >= (offered ? ourStamp : max(Date(), ourStamp))
            func merged(_ complete: Bool) -> [Bookmark] {
                ICloudMerge.merge(bookmarks: theirs, ours: mine, base: base, theirsNewer: newer, complete: complete)
            }
            met = merged(complete)
            let gone = ICloudMerge.gone(mine, from: met)
            // Nothing is taken away that couldn't be kept in a file first.
            if !gone.isEmpty, !local.keep(mine, losing: gone) { met = merged(false) }
        }
        if met != mine { local.adopt(bookmarks: met) }
        let due = offer(bookmarks: met, beside: ICloudMerge.joined(before), joining: joining, now: Date())
        // Theirs has all of ours: nothing to send, and the join is over.
        for key in cloud.keys where !due.contains(key) { meta.joining?.remove(key) }
        send(due)
    }

    /// A record from iCloud, by the engine. `fields`: the server's own.
    func arrived(_ key: String, data: Data, at: Date, fields: Data?) {
        if ICloudMerge.bookmarksPart(key) != nil {
            fetched([(key, data, at, fields)], gone: [])
            return
        }
        meta.fields[key] = fields
        // Joining: everything before the first fetch is done, and after it
        // a record whose first write from here iCloud hasn't taken yet.
        // That one and this have never met (two devices turned on at the
        // same moment): whichever stamp is later, taking one would lose
        // the other, so they are put together as joining does.
        let first = !meta.joined || meta.joining?.contains(key) == true
        let ours = meta.values[key] == nil ? nil : meta.at[key]
        if SyncRules.arrival(joining: first, ours: ours, theirs: at) == .stale {
            // Ours is newer: it goes up again over this one.
            engine?.save([key])
            return
        }
        meta.at[key] = at
        meta.values[key] = data
        let decoder = JSONDecoder()

        // Kept as this app writes it, so the same thing never reads as a
        // change and goes back up.
        func canonical<T: Codable>(_ value: T) {
            if let data = try? Sync.encoder.encode(value) { meta.values[key] = data }
        }

        if key.hasPrefix("device.") {
            let id = String(key.dropFirst(7))
            if id != meta.device, let tabs = try? decoder.decode(DeviceTabs.self, from: data) {
                others[id] = tabs
            }
        } else if key.hasPrefix("pins.") {
            guard var defs = try? decoder.decode([PinDef].self, from: data) else { return }
            // Kept as it came, every field, for putPins.
            guard key == "pins.\(pinSpace)", Prefs.shared.syncPins else { save(); return }
            if first, let browser {
                // Joining: these pins and the ones already here, together.
                defs = SyncRules.union(pins: defs, browser.pinDefs)
                meta.at[key] = .distantPast
                meta.joining = (meta.joining ?? []).union([key])
            }
            browser?.adopt(pins: defs)
            if first, let browser {
                // Past the first fetch, the two together go up now, over
                // the version just read. When they are that version,
                // nothing goes and the join is over for this record.
                putPins(browser.pinDefs)
                settle()
            }
        } else if key == "spaces" {
            let shown = pinSpace
            spaces = (try? decoder.decode([SpaceInfo].self, from: data)) ?? []
            if let chosen = Prefs.shared.syncSpace.flatMap(UUID.init(uuidString:)),
               !spaces.isEmpty, !spaces.contains(where: { $0.id == chosen }) {
                Prefs.shared.syncSpace = nil
            }
            // Another space now: its pins, from what already came.
            if pinSpace != shown, Prefs.shared.syncPins { choose(space: pinSpace) }
        } else if key == "settings" {
            if let settings = try? decoder.decode(SharedSettings.self, from: data) {
                canonical(settings)
                local.adopt(settings: settings)
            }
        }
        showFolders()
        save()
    }

    /// A record gone from iCloud.
    func removed(_ key: String) {
        if ICloudMerge.bookmarksPart(key) != nil { receive(bookmarks: [(key, nil, .distantPast)]); return }
        forget(key)
        if key.hasPrefix("device.") { others[String(key.dropFirst(7))] = nil }
        if key == "spaces" { spaces = [] }
        showFolders()
        save()
    }

    private func forget(_ key: String) {
        meta.values[key] = nil
        meta.at[key] = nil
        meta.fields[key] = nil
        meta.unsent?.remove(key)
        meta.joining?.remove(key)
        if ICloudMerge.bookmarksPart(key) != nil { meta.bookmarksBase?[key] = nil }
    }

    /// What goes up for a key, on the server's last fields so it isn't
    /// taken for a stranger.
    func outgoing(_ key: String) -> (data: Data, at: Date, fields: Data?)? {
        guard let data = meta.values[key] else { return nil }
        return (data, meta.at[key] ?? Date(), meta.fields[key])
    }

    /// Taken by iCloud: no longer owed, and the join is over for it.
    /// `data`: what was taken, when the engine says.
    func saved(_ key: String, fields: Data?, data: Data? = nil) {
        meta.fields[key] = fields
        if ICloudMerge.bookmarksPart(key) != nil, let kept = meta.values[key] {
            var base = bookmarksBase()
            base[key] = data.flatMap(ICloudMerge.canonical) ?? kept
            meta.bookmarksBase = base
        }
        meta.unsent?.remove(key)
        meta.joining?.remove(key)
        save()
    }

    /// A save refused: someone else's version is there. The newer stays,
    /// but for bookmarks, where the two are met.
    func conflict(_ key: String, serverData: Data?, serverAt: Date, fields: Data?) {
        if ICloudMerge.bookmarksPart(key) != nil, let serverData {
            // Read a later one since, by a fetch: ours is only sent again.
            if CloudKitEngine.isOlder(fields, than: meta.fields[key]) {
                engine?.save([key])
            } else {
                fetched([(key, serverData, serverAt, fields)], gone: [])
            }
            return
        }
        meta.fields[key] = fields
        defer { save() }
        // Still joining for it: theirs is merged in, not weighed (`arrived`).
        let joining = meta.joining?.contains(key) == true && serverData != nil
        if SyncRules.arrival(joining: joining, ours: meta.at[key], theirs: serverAt) == .stale {
            engine?.save([key])
        } else {
            // Ours wasn't taken and isn't owed any more: what goes up
            // next, if anything, `arrived` offers.
            meta.unsent?.remove(key)
            meta.at[key] = nil
            if let serverData { arrived(key, data: serverData, at: serverAt, fields: fields) }
            settle()
        }
    }

    /// Gone from iCloud since it was last written: sent again as new.
    func forgetFields(_ key: String) {
        meta.fields[key] = nil
        engine?.save([key])
        save()
    }

    /// One batch is through: whether iCloud took anything of it, and what
    /// it couldn't, said plainly.
    func sent(any: Bool, problem: String?) {
        if let problem {
            self.problem = problem
            uploadFailed = true
        } else if uploadFailed, any {
            self.problem = nil
            uploadFailed = false
        }
    }

    private var uploadFailed = false

    /// What a record is, for the line when it can't go up.
    static func what(_ key: String) -> String {
        if key.hasPrefix("device.") { return String(localized: "open tabs") }
        if key.hasPrefix("pins.") { return String(localized: "pins") }
        if ICloudMerge.bookmarksPart(key) != nil { return String(localized: "bookmarks") }
        return key == "settings" ? String(localized: "settings") : String(localized: "something")
    }

    static func upload(_ key: String, failed error: CKError) -> String {
        let why = say(error)
        return String(localized: "Couldn't send \(what(key)): \(why)")
    }

    func account(signedIn: Bool) {
        if signedIn {
            problem = nil
            Task.detached { await self.join() }
            return
        }
        // Another person's iCloud, or none: nothing of the last one stays.
        meta = Meta(device: meta.device)
        others = [:]
        spaces = []
        showFolders()
        problem = String(localized: "Signed out of iCloud")
        save()
    }

    func state(_ update: CKSyncEngine.State.Serialization) {
        meta.state = update
        save()
    }

    /// Lun's data was deleted from iCloud, here or on another device:
    /// sync turns off rather than putting it all back. What is on this
    /// device stays.
    func zoneGone() {
        meta = Meta(device: meta.device)
        others = [:]
        spaces = []
        showFolders()
        save()
        engine = nil
        if Prefs.shared.sync { Prefs.shared.turnSync(false) }
        problem = String(localized: "Sync was turned off: Lun's data was deleted from iCloud.")
    }

    // MARK: kept on disk

    private var saving = false

    private func save() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.write()
        }
    }

    /// After the lists it speaks of, on the queue that writes them: one that
    /// says a bookmark was read, beside a bookmarks.json from before it,
    /// would send that bookmark's deletion at the next launch.
    private func write(now: Bool = false) {
        guard saving else { return }
        saving = false
        Store.put(meta, in: file, now: now)
    }

    /// Put away, where iOS may end Lun without a word: what is kept is
    /// written now, not in half a second. The last pin unpinned or the
    /// last bookmark deleted a moment ago is stamped in it; left unwritten,
    /// it would read at the next launch as a list that didn't load, and
    /// come back (`recover`).
    func flush() { write(now: true) }

    fileprivate static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return encoder
    }()

    static func say(_ error: Error) -> String {
        guard let error = error as? CKError else { return error.localizedDescription }
        switch error.code {
        case .notAuthenticated:
            return Device.pad
                ? String(localized: "Sign in to iCloud in the iPad's Settings to sync.")
                : String(localized: "Sign in to iCloud in the iPhone's Settings to sync.")
        case .quotaExceeded: return String(localized: "Your iCloud is full.")
        case .limitExceeded: return String(localized: "Too big for iCloud to take in one piece.")
        case .networkFailure, .networkUnavailable: return String(localized: "Offline. Sync carries on when you're back.")
        default: return error.localizedDescription
        }
    }
}

// MARK: - bookmarks

/// The Mac's bookmarks, here: folders and sites, kept in a small file and,
/// with sync on, the same on every device.
@MainActor
final class Bookmarks: ObservableObject {
    static let shared = Bookmarks()

    @Published private(set) var roots: [Bookmark] = []

    private static var file: URL { Store.file("bookmarks.json") }

    private init() {
        if let data = try? Data(contentsOf: Bookmarks.file),
           let saved = try? JSONDecoder().decode([Bookmark].self, from: data) {
            roots = saved
        }
    }

    func add(_ url: URL, title: String) {
        roots.append(Bookmark(title: title.isEmpty ? Address.pretty(url) : title, url: url.absoluteString))
        changed()
    }

    func remove(_ id: Bookmark.ID) {
        roots = Bookmarks.removing(id, from: roots)
        changed()
    }

    /// A name, an address or a folder changed. Nothing written, and nothing
    /// sent to the Mac, when it comes out the same.
    private func put(_ fresh: [Bookmark]) {
        guard fresh != roots else { return }
        roots = fresh
        changed()
    }

    /// `url` is left out for a folder.
    func edit(_ id: Bookmark.ID, title: String, url: String?) {
        put(Bookmarks.changing(id, in: roots) { node in
            node.title = title
            if !node.isFolder, let url { node.url = url }
        })
    }

    func add(_ node: Bookmark, to folder: Bookmark.ID?) {
        put(Bookmarks.adding(node, to: folder, in: roots))
    }

    func move(_ id: Bookmark.ID, to folder: Bookmark.ID?) {
        put(Bookmarks.moving(id, to: folder, in: roots))
    }

    func reorder(in folder: Bookmark.ID?, from: IndexSet, to: Int) {
        guard let folder else {
            var fresh = roots
            fresh.move(fromOffsets: from, toOffset: to)
            return put(fresh)
        }
        put(Bookmarks.changing(folder, in: roots) { $0.children?.move(fromOffsets: from, toOffset: to) })
    }

    func contains(_ url: URL?) -> Bool {
        guard let url else { return false }
        return Bookmarks.flat(roots).contains { $0.url == url.absoluteString }
    }

    /// From iCloud, met with what is here already (Sync.receive).
    func adopt(_ fresh: [Bookmark]) {
        guard fresh != roots else { return }
        roots = fresh
        write()
    }

    private func changed() {
        write()
        Sync.shared.putBookmarks(roots)
    }

    private func write() {
        Store.put(roots, in: Bookmarks.file)
    }

    static func flat(_ nodes: [Bookmark]) -> [Bookmark] {
        nodes.flatMap { node in [node] + flat(node.children ?? []) }
    }

    static func changing(_ id: Bookmark.ID, in nodes: [Bookmark], _ change: (inout Bookmark) -> Void) -> [Bookmark] {
        nodes.map { node in
            var node = node
            if node.id == id {
                change(&node)
            } else if let children = node.children {
                node.children = changing(id, in: children, change)
            }
            return node
        }
    }

    /// Last in the folder, or at the top level without one. A folder gone
    /// meanwhile (deleted on the Mac) means the top level: never lost.
    static func adding(_ node: Bookmark, to folder: Bookmark.ID?, in nodes: [Bookmark]) -> [Bookmark] {
        guard let folder, flat(nodes).contains(where: { $0.id == folder && $0.isFolder }) else { return nodes + [node] }
        return changing(folder, in: nodes) { $0.children = ($0.children ?? []) + [node] }
    }

    /// Never into itself or a folder inside it, and where it is already it
    /// keeps its place.
    static func moving(_ id: Bookmark.ID, to folder: Bookmark.ID?, in nodes: [Bookmark]) -> [Bookmark] {
        guard let node = flat(nodes).first(where: { $0.id == id }), parent(of: id, in: nodes) != folder else { return nodes }
        if let folder, flat([node]).contains(where: { $0.id == folder }) { return nodes }
        return adding(node, to: folder, in: removing(id, from: nodes))
    }

    /// The folder it is in, nil at the top level.
    static func parent(of id: Bookmark.ID, in nodes: [Bookmark]) -> Bookmark.ID? {
        flat(nodes).first { $0.children?.contains { $0.id == id } == true }?.id
    }

    /// Every folder with how deep it is, but for one and what's in it.
    static func folders(in nodes: [Bookmark], but id: Bookmark.ID? = nil, depth: Int = 0) -> [(node: Bookmark, depth: Int)] {
        nodes.filter { $0.isFolder && $0.id != id }
            .flatMap { [($0, depth)] + folders(in: $0.children ?? [], but: id, depth: depth + 1) }
    }

    /// Those with every word in their name or address.
    static func matching(_ words: String, in nodes: [Bookmark]) -> [Bookmark] {
        let words = words.split(whereSeparator: \.isWhitespace)
        return flat(nodes).filter { node in
            words.allSatisfy {
                node.title.localizedStandardContains($0) || node.url?.localizedStandardContains($0) == true
            }
        }
    }

    private static func removing(_ id: Bookmark.ID, from nodes: [Bookmark]) -> [Bookmark] {
        nodes.compactMap { node in
            guard node.id != id else { return nil }
            var node = node
            if let children = node.children { node.children = removing(id, from: children) }
            return node
        }
    }
}

// MARK: - the browser's side

extension DeviceTabs {
    /// This iPhone's open tabs, as the others see them.
    static func ios(_ pages: [Page]) -> DeviceTabs {
        DeviceTabs(name: UIDevice.current.model, platform: "ios", at: Date(), tabs: pages)
    }

    /// The tabs a profile wrote down: the same ones the browser would offer.
    /// A file has no private tabs in it.
    static func ios(_ shape: Session.Shape) -> DeviceTabs {
        ios(shape.tabs.compactMap { entry in
            guard entry.pin == nil, URL(string: entry.url)?.scheme?.hasPrefix("http") == true else { return nil }
            return Page(url: entry.url, title: entry.title)
        })
    }
}

extension Browser {
    /// This device's open tabs, as the others see them.
    var deviceTabs: DeviceTabs {
        DeviceTabs.ios(tabs.compactMap { tab in
            guard !tab.isPrivate, tab.pin == nil, let url = tab.address, url.scheme?.hasPrefix("http") == true
            else { return nil }
            return DeviceTabs.Page(url: url.absoluteString, title: tab.title)
        })
    }

    /// The pins here, as the Mac keeps them.
    var pinDefs: [PinDef] {
        tabs.compactMap { tab in
            guard let letter = tab.pin else { return nil }
            if tab.pinID == nil { tab.pinID = UUID() }
            let home = tab.pinHome ?? tab.address
            return PinDef(id: tab.pinID!, letter: letter, home: home?.absoluteString ?? "", title: tab.title, name: tab.pinName,
                          listed: tab.pinListed, folder: tab.pinFolder)
        }
    }

    /// Pins from iCloud: the same ones, in the same order, here.
    func adopt(pins defs: [PinDef]) {
        objectWillChange.send()
        var kept: [Tab] = []
        var pinned = tabs.filter { $0.pin != nil }
        for def in defs {
            let home = URL(string: def.home)
            if let index = pinned.firstIndex(where: { $0.pinID == def.id })
                ?? pinned.firstIndex(where: { $0.pinID == nil && ($0.pinHome ?? $0.address) == home }) {
                let tab = pinned.remove(at: index)
                tab.pinID = def.id
                tab.pin = def.letter
                tab.pinName = def.name
                tab.pinHome = home
                tab.pinListed = def.listed
                tab.pinFolder = def.folder
                kept.append(tab)
            } else if let home {
                let tab = makeTab()
                bring(tab)
                tab.pin = def.letter
                tab.pinID = def.id
                tab.pinName = def.name
                tab.pinHome = home
                tab.pinListed = def.listed
                tab.pinFolder = def.folder
                tab.restore(home, title: def.title)
                tab.icon = Favicons.shared.cached(home)
                if tab.icon == nil { Favicons.shared.prefetch(home) }
                kept.append(tab)
            }
        }
        // Pins gone elsewhere: their tabs stay, unpinned.
        for tab in pinned {
            tab.pin = nil; tab.pinID = nil; tab.pinHome = nil; tab.pinName = nil; tab.pinListed = nil; tab.pinFolder = nil
        }
        let loose = tabs.filter { $0.pin == nil && !kept.contains($0) }
        let next = kept + loose
        if next.map(\.id) != tabs.map(\.id) || !pinned.isEmpty {
            setTabs(next)
        }
        remember()
    }
}

extension Prefs {
    var shared: SharedSettings {
        SharedSettings(engine: engine.rawValue, custom: customEngine, suggest: customSuggest, look: look.rawValue)
    }

    func adopt(_ settings: SharedSettings) {
        if let raw = settings.engine, let engine = Engine(rawValue: raw), engine != self.engine { self.engine = engine }
        if let custom = settings.custom, custom != customEngine { customEngine = custom }
        if let suggest = settings.suggest, suggest != customSuggest { customSuggest = suggest }
        if let raw = settings.look, let look = Look(rawValue: raw), look != self.look { self.look = look }
    }
}

// MARK: - what shows

/// The other devices' open tabs: one tap opens one here.
struct OtherTabs: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var sync = Sync.shared
    @Environment(\.dismiss) private var done

    private var devices: [(String, DeviceTabs)] {
        // Every device that has synced, even with nothing open: hidden, a
        // Mac whose tabs are all in another profile (only Personal syncs)
        // looked the same as a Mac that never synced (26 Nov).
        sync.others.sorted { $0.value.at > $1.value.at }
    }

    var body: some View {
        NavigationStack {
            List {
                if devices.isEmpty {
                    Text("Nothing open on your other devices, or they haven't synced yet.")
                        .foregroundStyle(Palette.muted)
                }
                ForEach(devices, id: \.0) { _, device in
                    Section {
                        if device.tabs.isEmpty {
                            Text(device.platform == "macos"
                                ? String(localized: "No open tabs. On a Mac, only the Personal profile's tabs come here.")
                                : String(localized: "No open tabs."))
                                .font(.scaled(14))
                                .foregroundStyle(Palette.muted)
                        }
                        ForEach(device.tabs, id: \.self) { page in
                            Button {
                                Feel.tick()
                                if let url = URL(string: page.url) { browser.open(url) }
                                done()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(page.title.isEmpty ? page.url : page.title)
                                        .font(.scaled(15))
                                        .foregroundStyle(Palette.ink)
                                        .lineLimit(1)
                                    Text(URL(string: page.url).map { Address.host($0) } ?? page.url)
                                        .font(.scaled(12.5))
                                        .foregroundStyle(Palette.muted)
                                        .lineLimit(1)
                                }
                            }
                        }
                    } header: {
                        Text(device.name.isEmpty ? (device.platform == "macos" ? String(localized: "On your Mac") : String(localized: "On another device")) : String(localized: "On \(device.name)"))
                    } footer: {
                        Text(device.at.formatted(.relative(presentation: .named)))
                    }
                }
            }
            .navigationTitle("Other devices")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done() } }
            }
            .refreshable { sync.refresh() }
        }
        .tint(Palette.ink)
    }
}

/// A site's own small icon, the one its tab wears: the letter until it is
/// there. Fetched once and kept (Favicons), then drawn at once.
struct SiteIcon: View {
    let url: URL?
    var size: CGFloat = 24
    @State private var icon: UIImage?

    var body: some View {
        Mark(icon: icon, letter: String((url.map { Address.host($0) } ?? "").prefix(1)).uppercased(), size: size)
            .onAppear(perform: load)
            .onReceive(NotificationCenter.default.publisher(for: Favicons.came)) { _ in load() }
    }

    private func load() {
        guard let url else { return }
        if let found = Favicons.shared.cached(url) {
            if icon == nil { icon = found }
        } else {
            Favicons.shared.prefetch(url)
        }
    }
}
