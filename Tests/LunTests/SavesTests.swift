import XCTest
@testable import Lun

/// What was written last is what is on disk, and nothing waits to be
/// written once Lun is put away.
@MainActor
final class SavesTests: XCTestCase {
    private let id = UUID()

    override func tearDown() async throws {
        Profiles.erase(id)
    }

    private func entry(_ url: String, title: String = "") -> Session.Entry {
        Session.Entry(url: url, title: title, pin: nil, key: nil)
    }

    func testTheLastListOfTabsWrittenIsTheOneKept() {
        // A long list first: the short one after it used to be done sooner,
        // and the long one landed on top.
        let long = (0..<400).map { entry("https://old.example/\($0)", title: String(repeating: "x", count: 400)) }
        for round in 0..<30 {
            Session.write(.init(tabs: long, active: 0), to: Profiles.session(id))
            Session.write(.init(tabs: [entry("https://new.example/\(round)")], active: 0), to: Profiles.session(id))
            Store.settle()
            XCTAssertEqual(Session.read(from: Profiles.session(id)).tabs.map(\.url), ["https://new.example/\(round)"])
        }
    }

    func testAWriteNowComesAfterTheOnesWaiting() {
        let long = (0..<400).map { entry("https://old.example/\($0)") }
        Session.write(.init(tabs: long, active: 0), to: Profiles.session(id))
        Session.write(.init(tabs: [], active: -1), to: Profiles.session(id), now: true)
        Store.settle()
        XCTAssertTrue(Session.read(from: Profiles.session(id)).tabs.isEmpty)
    }

    func testPutAwayTheTabsAndTheHistoryAreOnDisk() throws {
        let browser = Browser(profile: id)
        defer { browser.retire() }
        browser.open(try XCTUnwrap(URL(string: "https://saved.example/")))
        browser.history.record(try XCTUnwrap(URL(string: "https://saved.example/")), title: "Saved")
        browser.rest()
        XCTAssertEqual(Session.read(from: Profiles.session(id)).tabs.map(\.url), ["https://saved.example/"])
        XCTAssertTrue(History(profile: id).visited(site: "saved.example"))
    }

    func testTheLastTabClosedStaysClosed() async throws {
        let browser = Browser(profile: id)
        defer { browser.retire() }
        browser.open(try XCTUnwrap(URL(string: "https://closed.example/")))
        browser.rest()
        browser.close(try XCTUnwrap(browser.active))
        try await Task.sleep(for: .seconds(1.5))
        Store.settle()
        XCTAssertTrue(Session.read(from: Profiles.session(id)).tabs.isEmpty)
    }
}
