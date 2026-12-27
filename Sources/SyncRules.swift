import Foundation

// The two rules that keep one device from clearing what another has in
// iCloud, as the Mac follows them (its SYNC.md, "Rules"), worked out with
// nothing of CloudKit in them: values in, a decision out. Sync.swift asks,
// SyncRulesTests checks.
//
//   - Nothing is never where a device starts. "Nothing" is an empty
//     pins.<space>, pinfolders.<space> or bookmarks, and the settings a new install has. It
//     goes up only over a record this device has read or written, when the
//     last one is removed here while Lun runs. A launch that finds nothing
//     where the record has something (a file that didn't read) takes the
//     record's first. Stamped like anything else, nothing sent by mistake
//     is the latest, and clears that record on the Mac.
//   - A join is over, record by record, when iCloud has taken this
//     device's first write of it. Until then another device's version is
//     merged with ours as joining merges, whatever the two stamps say: two
//     devices turned on at the same moment each read iCloud before the
//     other's records are there, and taking the later stamp would lose
//     everything the other had.
//
// Bookmarks follow both, and are met one by one besides, with their own
// answer to what is lost and what was deleted (BookmarkMerge.swift).
//
// The iPhone writes pins.<space>, bookmarks (and its parts), settings and
// its own device.<id>. It never writes spaces or pinfolders.<space> from
// anything of its own.

enum SyncRules {
    // MARK: nothing is never where a device starts

    /// The settings a new install has. The suggestions address is the
    /// Mac's: unset here, empty once the Mac's have come.
    static func isStart(_ settings: SharedSettings) -> Bool {
        (settings.engine ?? Engine.standard.rawValue) == Engine.standard.rawValue
            && (settings.custom ?? "").isEmpty
            && (settings.suggest ?? "").isEmpty
            && (settings.look ?? Look.system.rawValue) == Look.system.rawValue
    }

    static func isBookmarks(_ key: String) -> Bool { key == "bookmarks" || key.hasPrefix("bookmarks.") }

    /// Whether a record's JSON says nothing: no pins, no pin folders, no
    /// bookmarks, the settings a new install has. Never a device's open tabs: only that
    /// device writes them, and none open is what it has. JSON that can't
    /// be read isn't nothing either.
    static func isNothing(_ key: String, _ data: Data) -> Bool {
        if key.hasPrefix("pins.") || key.hasPrefix("pinfolders.") || isBookmarks(key) {
            return ((try? JSONSerialization.jsonObject(with: data)) as? [Any])?.isEmpty == true
        }
        if key == "settings" {
            return (try? JSONDecoder().decode(SharedSettings.self, from: data)).map(isStart) ?? false
        }
        return false
    }

    /// Whether this may go up at all. Nothing goes only over a record this
    /// device has read or written: with nothing and no record it writes no
    /// record, and a missing record reads as nothing.
    static func sends(_ key: String, _ data: Data, over record: Data?) -> Bool {
        !isNothing(key, data) || record != nil
    }

    /// Whether what is here comes back from the record before anything
    /// goes up: nothing here, and something in the record as last written
    /// or read. Nobody removed it, or the record would say nothing too (a
    /// removal is stamped and kept as it is made).
    static func recovers(mineEmpty: Bool, _ key: String, record: Data?) -> Bool {
        guard mineEmpty, let record else { return false }
        return !isNothing(key, record)
    }

    /// What the last run offered and never saw taken, to hand to the
    /// engine again: only what is still kept.
    static func reoffered(_ unsent: Set<String>, values: [String: Data]) -> [String] {
        unsent.filter { values[$0] != nil }.sorted()
    }

    // MARK: a join is over when iCloud has taken the first write

    /// Whether writing this record is a first write of it: nothing read or
    /// written under it. A device's own tabs are nobody else's to cross.
    static func isFirstWrite(_ key: String, over record: Data?) -> Bool {
        record == nil && !key.hasPrefix("device.")
    }

    enum Arrival: Equatable {
        /// Ours is newer: theirs is ignored, and ours goes up again.
        case stale
        /// Still joining for it: theirs and ours together, whatever the
        /// stamps, and the two go up over the version just read.
        case merged
        /// Theirs is kept, and applied here.
        case taken
    }

    /// Another device's version of a record, fetched or handed back with a
    /// conflict. `ours`: when ours last changed, nil with none kept. Never
    /// asked of bookmarks, which are met one by one (BookmarkMerge.swift).
    static func arrival(joining: Bool, ours: Date?, theirs: Date) -> Arrival {
        if joining { return .merged }
        if let ours, ours > theirs { return .stale }
        return .taken
    }

    /// The records still joining once everything here has been offered:
    /// those with a write iCloud hasn't taken yet. A union that added
    /// nothing to the version read has nothing to send, and its join is
    /// over.
    static func stillJoining(_ joining: Set<String>, unsent: Set<String>) -> Set<String> {
        joining.intersection(unsent)
    }

    /// Joining: iCloud's pins, then each of ours not already there by id
    /// or by address.
    static func union(pins theirs: [PinDef], _ ours: [PinDef]) -> [PinDef] {
        var all = theirs
        for mine in ours where !all.contains(where: { $0.id == mine.id || $0.home == mine.home }) {
            all.append(mine)
        }
        return all
    }

    /// Joining: iCloud's pin folders, then each of ours not already there
    /// by id. A folder has no address to match by.
    static func union(folders theirs: [PinFolderDef], _ ours: [PinFolderDef]) -> [PinFolderDef] {
        var all = theirs
        for mine in ours where !all.contains(where: { $0.id == mine.id }) {
            all.append(mine)
        }
        return all
    }
}
