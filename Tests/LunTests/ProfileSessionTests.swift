import XCTest
@testable import Lun

// Each profile's tabs, closed pages and history in files of its own, and a
// profile left written down before the next one reads anything. A profile
// id of the test's own, its files removed after.
@MainActor
final class ProfileSessionTests: XCTestCase {
    private let id = UUID()

    private var files: [URL] {
        [Profiles.session(id), Profiles.closed(id), Profiles.history(id), Profiles.searches(id)]
    }

    override func tearDown() async throws {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }

    private func entry(_ url: String, key: String) -> Session.Entry {
        Session.Entry(url: url, title: url, pin: nil, key: key)
    }

    func testASessionIsReadFromTheFileItWasWrittenTo() {
        let shape = Session.Shape(tabs: [entry("https://example.com/", key: "a")], active: 0)
        Session.write(shape, to: Profiles.session(id), now: true)
        XCTAssertEqual(Session.read(from: Profiles.session(id)).tabs.map(\.url), ["https://example.com/"])
        XCTAssertTrue(Session.read(from: Profiles.session(UUID())).tabs.isEmpty, "another profile has none")
        XCTAssertEqual(Session.keys(in: [Profiles.session(id), Profiles.session(UUID())]), ["a"])
    }

    func testClosedPagesAreTheProfilesOwn() {
        Session.writeClosed([entry("https://example.org/", key: "b")], to: Profiles.closed(id), now: true)
        XCTAssertEqual(Session.readClosed(from: Profiles.closed(id)).map(\.url), ["https://example.org/"])
        XCTAssertTrue(Session.readClosed(from: Profiles.closed(UUID())).isEmpty)
    }

    func testHistoryIsTheProfilesOwnAndFlushedAtOnce() throws {
        let history = History(profile: id)
        history.record(try XCTUnwrap(URL(string: "https://work.example.com/")), title: "Work")
        history.record(search: "quarterly report")
        history.flush()
        let again = History(profile: id)
        XCTAssertTrue(again.visited(site: "work.example.com"), "written before flush returned")
        XCTAssertEqual(again.searches(for: "quar"), ["quarterly report"])
        XCTAssertFalse(History(profile: UUID()).visited(site: "work.example.com"))
    }

    func testALeftProfileIsWrittenDownAndComesBackWhereItWas() throws {
        let shape = Session.Shape(tabs: [entry("https://one.example/", key: "k1"), entry("https://two.example/", key: "k2")], active: 1)
        Session.write(shape, to: Profiles.session(id), now: true)

        let browser = Browser(profile: id)
        XCTAssertEqual(browser.tabs.map(\.key), ["k1", "k2"])
        XCTAssertEqual(browser.activeIndex, 1)
        browser.retire()
        browser.remember(now: true) // a late write, after: nothing

        let back = Session.read(from: Profiles.session(id))
        XCTAssertEqual(back.tabs.map(\.url), ["https://one.example/", "https://two.example/"])
        XCTAssertEqual(back.active, 1)
    }
}
