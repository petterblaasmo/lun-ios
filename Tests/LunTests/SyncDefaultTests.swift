import XCTest
@testable import Lun

// Sync with iCloud starts only where somebody turned its switch on, for now
// (SyncDefault.asksFirst). Sync really starting is not tried here: an
// unsigned simulator build traps in CKContainer, which is also why the
// tests' app is launched with `-sync <false/>`.
@MainActor
final class SyncDefaultTests: XCTestCase {
    private var suite = ""
    private var store = UserDefaults.standard

    override func setUp() async throws {
        suite = "SyncDefaultTests." + UUID().uuidString
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
    }

    func testANewInstallHasSyncOff() {
        XCTAssertFalse(SyncDefault.on(saved: [:]))
        XCTAssertFalse(SyncDefault.on(store, domain: suite))
        XCTAssertFalse(SyncDefault.on(store, domain: nil), "no bundle to read: off")
    }

    func testALineLeftOnByABuildFromBeforeIsNotTakenUp() {
        XCTAssertFalse(SyncDefault.on(saved: ["sync": true]))
        store.set(true, forKey: "sync")
        XCTAssertFalse(SyncDefault.on(store, domain: suite))
    }

    func testOnlyOnWithTheLineThatSaysItWasTurnedOnHere() {
        XCTAssertTrue(SyncDefault.on(saved: ["sync": true, "sync.asked": true]))
        XCTAssertFalse(SyncDefault.on(saved: ["sync": false, "sync.asked": true]))
        XCTAssertFalse(SyncDefault.on(saved: ["sync.asked": true]), "asked, and nothing about on")
        XCTAssertFalse(SyncDefault.on(saved: ["sync": "YES", "sync.asked": "YES"]), "words, as a command line gives them")
    }

    func testTheSwitchIsWrittenDownWithThatLine() {
        SyncDefault.write(true, to: store)
        XCTAssertTrue(SyncDefault.on(store, domain: suite))
        XCTAssertEqual(store.persistentDomain(forName: suite)?["sync.asked"] as? Bool, true)

        SyncDefault.write(false, to: store)
        XCTAssertFalse(SyncDefault.on(store, domain: suite))
        XCTAssertEqual(store.persistentDomain(forName: suite)?["sync"] as? Bool, false)
        XCTAssertNil(store.persistentDomain(forName: suite)?["sync.asked"], "off takes the line with it")

        // On by an older build's hand after it was turned off here.
        store.set(true, forKey: "sync")
        XCTAssertFalse(SyncDefault.on(store, domain: suite))
    }

    func testSyncGivenAsALaunchArgumentIsNotTakenUp() {
        let arguments = UserDefaults.argumentDomain
        let before = UserDefaults.standard.volatileDomain(forName: arguments)
        defer {
            UserDefaults.standard.removeVolatileDomain(forName: arguments)
            UserDefaults.standard.setVolatileDomain(before, forName: arguments)
        }
        UserDefaults.standard.removeVolatileDomain(forName: arguments)
        UserDefaults.standard.setVolatileDomain(["sync": true, "sync.asked": true], forName: arguments)

        XCTAssertTrue(UserDefaults.standard.bool(forKey: "sync"), "the defaults as they read do take it")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: "sync.asked"))
        XCTAssertFalse(SyncDefault.on(store, domain: suite))
        XCTAssertEqual(
            SyncDefault.on(.standard),
            SyncDefault.on(saved: Bundle.main.bundleIdentifier.flatMap(UserDefaults.standard.persistentDomain(forName:)) ?? [:]),
            "the app's own defaults: what it wrote down, whatever the command line says"
        )
    }

    func testWithoutAsksFirstItIsOnUnlessTurnedOff() {
        SyncDefault.asksFirst = false
        defer { SyncDefault.asksFirst = true }
        XCTAssertTrue(SyncDefault.on(saved: [:]))
        XCTAssertTrue(SyncDefault.on(saved: ["sync": true]))
        XCTAssertFalse(SyncDefault.on(saved: ["sync": false]))
    }

    func testAsksFirstIsOn() {
        XCTAssertTrue(SyncDefault.asksFirst, "until two devices have been tried against iCloud")
    }

    /// The gate itself. Here CKContainer traps (an unsigned build), so a
    /// start that got past the switch would also take the tests down.
    func testNothingStartsSyncWithTheSwitchOff() {
        XCTAssertFalse(Prefs.shared.sync, "the tests' app has never had the switch turned on")
        Sync.shared.start()
        XCTAssertFalse(Sync.shared.isOn)
        Sync.shared.refresh()
        XCTAssertFalse(Sync.shared.isOn)
    }
}
