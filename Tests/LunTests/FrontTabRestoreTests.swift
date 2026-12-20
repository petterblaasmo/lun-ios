import XCTest
@testable import Lun

/// With Close tabs on, the tab left in front is in front again after a
/// launch that closes tabs left alone: found by its own place in the list
/// written down, not by a count the closed tabs before it have moved. When
/// it was closed too, the launch opens on a new tab, not on a pin.
@MainActor
final class FrontTabRestoreTests: XCTestCase {
    private let now = Date()
    private let day: TimeInterval = 86_400

    private func entry(_ url: String, seen ago: TimeInterval, pin: String? = nil) -> Session.Entry {
        Session.Entry(url: url, title: url, pin: pin, key: url, seen: now.addingTimeInterval(-ago))
    }

    func testATabBeforeTheFrontOneLeftAloneKeepsTheFrontOneInFront() {
        let saved = Session.Shape(tabs: [
            entry("https://example.com/", seen: 3 * day),
            entry("https://example.org/", seen: 60),
            entry("https://en.wikipedia.org/wiki/Tab_(interface)", seen: 120),
        ], active: 1)
        let restoring = Browser.restoring(saved, closingAfter: day, now: now)
        XCTAssertEqual(restoring.back, [1, 2])
        XCTAssertEqual(restoring.front, 1)
    }

    func testTheFrontTabLeftAloneOpensOnANewTabNotThePin() {
        let saved = Session.Shape(tabs: [
            entry("https://en.wikipedia.org/wiki/Tab_(interface)", seen: 400_000, pin: "W"),
            entry("https://example.com/", seen: 3 * day),
            entry("https://example.org/", seen: 2 * day),
        ], active: 2)
        let restoring = Browser.restoring(saved, closingAfter: day, now: now)
        XCTAssertEqual(restoring.back, [0])
        XCTAssertNil(restoring.front)
    }

    func testLeftOnANewTabOpensOnANewTab() {
        let saved = Session.Shape(tabs: [entry("https://example.org/", seen: 60)], active: -1)
        XCTAssertNil(Browser.restoring(saved, closingAfter: day, now: now).front)
    }

    func testWithCloseTabsOffEveryTabComesBackAndTheFrontOneStays() {
        let saved = Session.Shape(tabs: [
            entry("https://example.com/", seen: 30 * day),
            entry("https://example.org/", seen: 60),
        ], active: 1)
        let restoring = Browser.restoring(saved, closingAfter: nil, now: now)
        XCTAssertEqual(restoring.back, [0, 1])
        XCTAssertEqual(restoring.front, 1)
    }
}
