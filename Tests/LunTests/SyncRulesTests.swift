import XCTest
@testable import Lun

// The two rules that keep an iPhone from clearing what the Mac has in
// iCloud, as SyncRules decides them. Sync itself needs iCloud and isn't run
// here: the first half asks the rules one at a time, the second plays them
// between a stand-in for iCloud and devices that keep one record the way
// Sync.putData, apply and sent do.
final class SyncRulesTests: XCTestCase {
    private static let pinsKey = "pins.00000000-0000-0000-0000-000000000001"

    private func pin(_ home: String) -> PinDef {
        PinDef(id: UUID(), letter: String(home.prefix(1)).uppercased(), home: "https://\(home)/", title: home)
    }

    private func json<T: Encodable>(_ value: T) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }

    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    private var start: SharedSettings {
        SharedSettings(engine: Engine.standard.rawValue, custom: "", suggest: nil, look: Look.system.rawValue)
    }

    // MARK: nothing is never where a device starts

    func testNoPinsNoBookmarksAndANewInstallsSettingsAreNothing() {
        XCTAssertTrue(SyncRules.isNothing(Self.pinsKey, Data("[]".utf8)))
        XCTAssertTrue(SyncRules.isNothing("bookmarks", Data("[]".utf8)))
        XCTAssertTrue(SyncRules.isNothing("bookmarks.2", Data(" [ ] ".utf8)), "however it is written")
        XCTAssertTrue(SyncRules.isNothing("settings", json(start)))
        var fromTheMac = start
        fromTheMac.suggest = ""
        XCTAssertTrue(SyncRules.isNothing("settings", json(fromTheMac)), "the Mac writes an empty suggestions address")
    }

    func testAPinABookmarkOrAChosenSettingIsSomething() {
        XCTAssertFalse(SyncRules.isNothing(Self.pinsKey, json([pin("example.com")])))
        XCTAssertFalse(SyncRules.isNothing("bookmarks", json([Bookmark(title: "Example", url: "https://example.com/")])))
        var chosen = start
        chosen.engine = Engine.duckduckgo.rawValue
        XCTAssertFalse(SyncRules.isNothing("settings", json(chosen)))
        chosen = start
        chosen.look = Look.dark.rawValue
        XCTAssertFalse(SyncRules.isNothing("settings", json(chosen)))
        XCTAssertFalse(SyncRules.isNothing(Self.pinsKey, Data("not json".utf8)), "what can't be read isn't nothing")
    }

    func testADevicesOwnTabsAreNeverNothing() {
        let none = DeviceTabs(name: "iPhone", platform: "ios", at: at(0), tabs: [])
        XCTAssertFalse(SyncRules.isNothing("device.6F1C", json(none)))
        XCTAssertTrue(SyncRules.sends("device.6F1C", json(none), over: nil), "no tabs open is what it has")
        XCTAssertFalse(SyncRules.isNothing("device.6F1C", Data("[]".utf8)))
    }

    func testNothingIsNotSentWhereNoRecordWasReadOrWritten() {
        XCTAssertFalse(SyncRules.sends(Self.pinsKey, Data("[]".utf8), over: nil))
        XCTAssertFalse(SyncRules.sends("bookmarks", Data("[]".utf8), over: nil))
        XCTAssertFalse(SyncRules.sends("settings", json(start), over: nil))
    }

    func testTheLastOneRemovedGoesUpOverTheRecord() {
        XCTAssertTrue(SyncRules.sends(Self.pinsKey, Data("[]".utf8), over: json([pin("example.com")])))
        XCTAssertTrue(SyncRules.sends("bookmarks", Data("[]".utf8), over: json([Bookmark(title: "A", url: "https://a.example/")])))
        var chosen = start
        chosen.engine = Engine.kagi.rawValue
        XCTAssertTrue(SyncRules.sends("settings", json(start), over: json(chosen)), "the settings put back")
    }

    func testSomethingGoesUpRecordOrNot() {
        let pins = json([pin("example.com")])
        XCTAssertTrue(SyncRules.sends(Self.pinsKey, pins, over: nil))
        XCTAssertTrue(SyncRules.sends(Self.pinsKey, pins, over: Data("[]".utf8)))
    }

    func testAStoreThatCameBackEmptyTakesTheRecords() {
        let record = json([pin("mail.example.com"), pin("example.com")])
        XCTAssertTrue(SyncRules.recovers(mineEmpty: true, Self.pinsKey, record: record))
        XCTAssertTrue(SyncRules.recovers(mineEmpty: true, "bookmarks",
                                         record: json([Bookmark(title: "A", url: "https://a.example/")])))
    }

    func testNothingComesBackWhereSomethingIsOrTheRecordSaysNothing() {
        let record = json([pin("example.com")])
        XCTAssertFalse(SyncRules.recovers(mineEmpty: false, Self.pinsKey, record: record), "what is here stays")
        XCTAssertFalse(SyncRules.recovers(mineEmpty: true, Self.pinsKey, record: nil), "a new install")
        XCTAssertFalse(SyncRules.recovers(mineEmpty: true, Self.pinsKey, record: Data("[]".utf8)),
                       "the last one was removed, here or elsewhere")
    }

    func testWhatWasOfferedAndNeverTakenIsOfferedAgain() {
        let values = ["bookmarks": Data("[]".utf8), Self.pinsKey: Data("[]".utf8), "settings": json(start)]
        XCTAssertEqual(SyncRules.reoffered(["bookmarks", Self.pinsKey], values: values), ["bookmarks", Self.pinsKey])
        XCTAssertEqual(SyncRules.reoffered([], values: values), [])
        XCTAssertEqual(SyncRules.reoffered(["bookmarks.2", "bookmarks"], values: values), ["bookmarks"],
                       "a part since deleted isn't a save any more")
    }

    // MARK: a join is over when iCloud has taken the first write

    func testAFirstWriteIsOneWithNothingReadUnderIt() {
        XCTAssertTrue(SyncRules.isFirstWrite(Self.pinsKey, over: nil))
        XCTAssertTrue(SyncRules.isFirstWrite("bookmarks", over: nil))
        XCTAssertTrue(SyncRules.isFirstWrite("settings", over: nil))
        XCTAssertFalse(SyncRules.isFirstWrite(Self.pinsKey, over: Data("[]".utf8)))
        XCTAssertFalse(SyncRules.isFirstWrite("device.6F1C", over: nil), "nobody else writes a device's tabs")
    }

    func testWhileJoiningAnotherDevicesVersionIsMergedWhateverTheStamps() {
        XCTAssertEqual(SyncRules.arrival(joining: true, ours: at(200), theirs: at(100)), .merged, "ours later")
        XCTAssertEqual(SyncRules.arrival(joining: true, ours: at(100), theirs: at(200)), .merged, "theirs later")
        XCTAssertEqual(SyncRules.arrival(joining: true, ours: nil, theirs: at(100)), .merged)
    }

    func testOnceTheJoinIsOverTheLatestWins() {
        XCTAssertEqual(SyncRules.arrival(joining: false, ours: at(200), theirs: at(100)), .stale)
        XCTAssertEqual(SyncRules.arrival(joining: false, ours: at(100), theirs: at(200)), .taken)
        XCTAssertEqual(SyncRules.arrival(joining: false, ours: at(100), theirs: at(100)), .taken)
        XCTAssertEqual(SyncRules.arrival(joining: false, ours: nil, theirs: at(100)), .taken, "nothing of ours kept")
    }

    func testAnEmptyListNobodyChoseNeverWins() {
        XCTAssertEqual(SyncRules.arrival(joining: false, ours: at(200), theirs: at(100), lost: true), .taken)
    }

    func testAUnionThatAddsNothingEndsTheJoin() {
        XCTAssertEqual(SyncRules.stillJoining(["bookmarks", Self.pinsKey], unsent: [Self.pinsKey, "settings"]),
                       [Self.pinsKey], "only what iCloud hasn't taken yet")
        XCTAssertEqual(SyncRules.stillJoining(["bookmarks"], unsent: []), [])
    }

    func testJoiningKeepsTheirPinsAndAddsOursByIdAndByAddress() {
        let mail = pin("mail.example.com"), news = pin("news.example.com"), mine = pin("example.org")
        var sameAddress = pin("mail.example.com")
        sameAddress.letter = "X"
        var sameID = news
        sameID.home = "https://elsewhere.example/"
        XCTAssertEqual(SyncRules.union(pins: [mail, news], [sameAddress, mine, sameID]), [mail, news, mine])
        XCTAssertEqual(SyncRules.union(pins: [], [mine]), [mine])
        XCTAssertEqual(SyncRules.union(pins: [mail], []), [mail])
    }

    func testNoPinFoldersAreNothingAndAFolderIsSomething() {
        let key = "pinfolders.00000000-0000-0000-0000-000000000001"
        XCTAssertTrue(SyncRules.isNothing(key, Data("[]".utf8)))
        XCTAssertFalse(SyncRules.isNothing(key, json([PinFolderDef(id: UUID(), name: "Work")])))
        XCTAssertFalse(SyncRules.isNothing(key, Data("not json".utf8)))
        XCTAssertFalse(SyncRules.sends(key, Data("[]".utf8), over: nil), "none and no record: no record")
    }

    func testJoiningKeepsTheirPinFoldersAndAddsOursById() {
        let work = PinFolderDef(id: UUID(), name: "Work"), news = PinFolderDef(id: UUID(), name: "News")
        let mine = PinFolderDef(id: UUID(), name: "Mine")
        var renamed = work
        renamed.name = "Job"
        XCTAssertEqual(SyncRules.union(folders: [work, news], [renamed, mine]), [work, news, mine])
        XCTAssertEqual(SyncRules.union(folders: [], [mine]), [mine])
        XCTAssertEqual(SyncRules.union(folders: [work], []), [work])
        var sameName = mine
        sameName.id = UUID()
        XCTAssertEqual(SyncRules.union(folders: [mine], [sameName]), [mine, sameName], "by id only, never by name")
    }

    // MARK: played out

    /// iCloud, for one record: a save is taken only over the version the
    /// device last saw, as CloudKit's serverRecordChanged has it.
    private struct Cloud {
        var data: Data?
        var at = Date.distantPast
        var change = 0
    }

    /// A device, for one space's pins: what it does around the rules is
    /// what Sync does around them.
    private struct Device {
        static let key = SyncRulesTests.pinsKey

        var pins: [PinDef]
        /// The record as last written or read, and its stamp (Meta.values, Meta.at).
        var record: Data?
        var at: Date?
        var seen = 0
        var joining = false
        var unsent = false
        /// Every save iCloud took from this device.
        var took: [Data] = []

        static func json(_ pins: [PinDef]) -> Data {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return (try? encoder.encode(pins)) ?? Data()
        }

        static func list(_ data: Data) -> [PinDef] { (try? JSONDecoder().decode([PinDef].self, from: data)) ?? [] }

        /// Sync.recover.
        mutating func launch() {
            if SyncRules.recovers(mineEmpty: pins.isEmpty, Device.key, record: record), let record {
                pins = Device.list(record)
            }
        }

        /// Sync.putData, then Sync.settle.
        mutating func offer(_ now: Date) {
            defer { if !unsent { joining = false } }
            let data = Device.json(pins)
            guard record != data, SyncRules.sends(Device.key, data, over: record) else { return }
            if SyncRules.isFirstWrite(Device.key, over: record) { joining = true }
            record = data
            at = now
            unsent = true
        }

        /// The first fetch, then what is here goes up (Sync.join).
        mutating func join(_ cloud: Cloud, _ now: Date) {
            joining = true
            fetch(cloud, now)
            offer(now)
        }

        mutating func fetch(_ cloud: Cloud, _ now: Date) {
            guard cloud.change != seen, let data = cloud.data else { return }
            seen = cloud.change
            apply(data, cloud.at, now)
        }

        /// The engine sending what is owed (Sync.sent): taken, or refused
        /// for another version there.
        mutating func send(_ cloud: inout Cloud, _ now: Date) {
            guard unsent, let record, let at else { return }
            if cloud.change == seen {
                cloud.data = record
                cloud.at = at
                cloud.change += 1
                seen = cloud.change
                took.append(record)
                unsent = false
                joining = false
                return
            }
            seen = cloud.change
            guard let theirs = cloud.data else { return }
            // Ours newer, and not joining: it goes again at the next send.
            if SyncRules.arrival(joining: joining, ours: at, theirs: cloud.at) == .stale { return }
            unsent = false
            self.at = nil
            apply(theirs, cloud.at, now)
        }

        /// Sync.apply.
        private mutating func apply(_ data: Data, _ stamp: Date, _ now: Date) {
            switch SyncRules.arrival(joining: joining, ours: record == nil ? nil : at, theirs: stamp) {
            case .stale:
                unsent = true
            case .merged:
                record = data
                at = stamp
                pins = SyncRules.union(pins: Device.list(data), pins)
                offer(now)
            case .taken:
                record = data
                at = stamp
                pins = Device.list(data)
            }
        }
    }

    func testAnIPhoneThatStartsWithNothingClearsNothingOnTheMac() {
        let mail = pin("mail.example.com"), news = pin("news.example.com")
        var cloud = Cloud(data: Device.json([mail, news]), at: at(100), change: 1)

        // A new install: nothing here, nothing read.
        var fresh = Device(pins: [])
        fresh.offer(at(200))
        fresh.send(&cloud, at(200))
        XCTAssertEqual(Device.list(cloud.data ?? Data()), [mail, news], "an offer before anything was read")
        fresh.join(cloud, at(201))
        fresh.send(&cloud, at(201))
        XCTAssertEqual(fresh.pins, [mail, news])
        XCTAssertEqual(fresh.took, [], "the Mac's pins are what it has: nothing to send")

        // One that had synced, and whose tabs didn't read at this launch.
        var broken = Device(pins: [], record: cloud.data, at: cloud.at, seen: cloud.change)
        broken.launch()
        broken.offer(at(300))
        broken.send(&cloud, at(300))
        XCTAssertEqual(broken.pins, [mail, news], "back from the record")
        XCTAssertEqual(broken.took, [])
        XCTAssertEqual(Device.list(cloud.data ?? Data()), [mail, news])
    }

    func testWithoutTakingTheRecordsFirstTheEmptyListWouldHaveGoneUp() {
        let mail = pin("mail.example.com")
        var cloud = Cloud(data: Device.json([mail]), at: at(100), change: 1)
        var broken = Device(pins: [], record: cloud.data, at: cloud.at, seen: cloud.change)
        // No `launch`: the hole as it was.
        broken.offer(at(300))
        broken.send(&cloud, at(300))
        XCTAssertEqual(cloud.data, Data("[]".utf8), "which is why a launch takes the record's before it offers")
    }

    func testTheLastPinUnpinnedWhileLunRunsGoesUp() {
        let mail = pin("mail.example.com")
        var cloud = Cloud(data: Device.json([mail]), at: at(100), change: 1)
        var phone = Device(pins: [mail], record: cloud.data, at: cloud.at, seen: cloud.change)
        phone.pins = []
        phone.offer(at(200))
        phone.send(&cloud, at(200))
        XCTAssertEqual(cloud.data, Data("[]".utf8))
        XCTAssertEqual(cloud.at, at(200))
    }

    func testARemovalStillWaitingAtQuitIsKeptAndSentAtTheNextLaunch() {
        let mail = pin("mail.example.com")
        var cloud = Cloud(data: Device.json([mail]), at: at(100), change: 1)
        var phone = Device(pins: [mail], record: cloud.data, at: cloud.at, seen: cloud.change)
        phone.pins = []
        phone.offer(at(200))
        // Lun is ended here: stamped and kept, never sent.
        XCTAssertEqual(phone.record, Data("[]".utf8))
        XCTAssertTrue(phone.unsent)

        phone.launch()
        XCTAssertEqual(phone.pins, [], "not taken for a list that didn't load")
        XCTAssertEqual(SyncRules.reoffered([Device.key], values: [Device.key: phone.record ?? Data()]), [Device.key])
        phone.send(&cloud, at(900))
        XCTAssertEqual(cloud.data, Data("[]".utf8))
        XCTAssertEqual(cloud.at, at(200), "stamped when it was made")
    }

    func testTwoDevicesTurnedOnAtTheSameMomentLoseNothing() {
        let mine = pin("example.org"), mail = pin("mail.example.com")
        // Whichever stamp is the later one.
        for (phoneAt, macAt) in [(at(100), at(101)), (at(101), at(100))] {
            var cloud = Cloud()
            var phone = Device(pins: [mine]), mac = Device(pins: [mail])
            // Each reads iCloud before the other's record is there.
            phone.join(cloud, phoneAt)
            mac.join(cloud, macAt)
            XCTAssertTrue(phone.joining)
            XCTAssertTrue(mac.joining)

            mac.send(&cloud, macAt)
            XCTAssertFalse(mac.joining, "iCloud took its first write")
            phone.send(&cloud, at(102))
            XCTAssertEqual(phone.pins, [mail, mine], "refused for the Mac's version: put together, not weighed")
            phone.send(&cloud, at(103))
            XCTAssertFalse(phone.joining)
            mac.fetch(cloud, at(104))

            XCTAssertEqual(mac.pins, [mail, mine])
            XCTAssertEqual(Device.list(cloud.data ?? Data()), [mail, mine])
        }
    }

    func testTheOtherDevicesVersionFetchedBeforeOursWasTakenIsMergedToo() {
        let mine = pin("example.org"), mail = pin("mail.example.com")
        var cloud = Cloud()
        var phone = Device(pins: [mine]), mac = Device(pins: [mail])
        phone.join(cloud, at(200))
        mac.join(cloud, at(100))
        mac.send(&cloud, at(100))
        // Ours is stamped later, and would have gone up over the Mac's.
        phone.fetch(cloud, at(201))
        XCTAssertEqual(phone.pins, [mail, mine])
        phone.send(&cloud, at(201))
        XCTAssertEqual(Device.list(cloud.data ?? Data()), [mail, mine])
    }

    func testAFirstWriteThatAddsNothingIsNotSentAndLatestWinsAfter() {
        let mail = pin("mail.example.com"), news = pin("news.example.com")
        var cloud = Cloud(data: Device.json([mail]), at: at(100), change: 1)
        var phone = Device(pins: [mail])
        phone.join(cloud, at(200))
        XCTAssertFalse(phone.joining, "the two together are the Mac's version")
        XCTAssertFalse(phone.unsent)

        // The Mac unpins one and pins another: taken as it is, nothing put back.
        cloud = Cloud(data: Device.json([news]), at: at(300), change: 2)
        phone.fetch(cloud, at(301))
        XCTAssertEqual(phone.pins, [news])
    }
}

// Only Personal syncs (SYNC.md): another profile in front, this iPhone still
// shows the others Personal's tabs, as its file has them, and no pins.
@MainActor
final class SyncProfilesTests: XCTestCase {
    func testPersonalsTabsAreReadFromItsFileAsTheBrowserWouldOfferThem() {
        let shape = Session.Shape(tabs: [
            Session.Entry(url: "https://example.com/", title: "Example", pin: nil, key: "a"),
            Session.Entry(url: "https://news.example/", title: "News", pin: "N", key: "b"),
            Session.Entry(url: "file:///etc/hosts", title: "Hosts", pin: nil, key: "c"),
        ], active: 0)
        let tabs = DeviceTabs.ios(shape)
        XCTAssertEqual(tabs.tabs, [DeviceTabs.Page(url: "https://example.com/", title: "Example")],
                       "pins travel as pins, and only web pages go")
        XCTAssertEqual(tabs.platform, "ios")
    }

    func testOnlyPersonalsBrowserSyncs() {
        let before = Sync.shared.browser
        defer { before.map(Sync.shared.attach) }
        let id = UUID()
        defer {
            for file in [Profiles.session(id), Profiles.closed(id), Profiles.history(id), Profiles.searches(id)] {
                try? FileManager.default.removeItem(at: file)
            }
        }
        let other = Browser(profile: id)
        XCTAssertNil(Sync.shared.browser, "another profile in front: nothing of it syncs")
        other.retire()
        let personal = Browser(profile: Profile.personalID)
        XCTAssertTrue(Sync.shared.browser === personal)
        personal.retire()
    }
}
