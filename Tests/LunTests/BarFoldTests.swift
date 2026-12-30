import XCTest
@testable import Lun

/// The bar folding with the page: it follows a slow drag, a flick can't close
/// it in one frame, and it turns round from where it is.
@MainActor
final class BarFoldTests: XCTestCase {
    private var chrome = Chrome()
    private var now: TimeInterval = 100

    override func setUp() {
        chrome = Chrome()
        now = 100
    }

    private func scroll(_ delta: CGFloat, after pause: TimeInterval = 1.0 / 60) {
        now += pause
        chrome.follow(.by(delta), now: now)
    }

    func testAShortScrollFoldsItPartOfTheWay() {
        for _ in 0..<11 { scroll(4) }
        XCTAssertEqual(chrome.fold, 44.0 / 112, accuracy: 0.001, "44 points used to be the whole way")
    }

    func testASlowDragFollowsThePage() {
        for _ in 0..<28 { scroll(4) }
        XCTAssertEqual(chrome.fold, 1, accuracy: 0.001)
    }

    func testAFlickTakesItsTime() {
        scroll(600)
        XCTAssertLessThan(chrome.fold, 0.2, "folded in one frame")
        var frames = 1
        while chrome.fold < 1, frames < 100 {
            scroll(60)
            frames += 1
        }
        XCTAssertGreaterThanOrEqual(frames, 9)
        XCTAssertLessThanOrEqual(frames, 12)
    }

    func testAFlickTakesTheSameTimeAt120() {
        scroll(600, after: 1.0 / 120)
        var frames = 1
        while chrome.fold < 1, frames < 200 {
            scroll(60, after: 1.0 / 120)
            frames += 1
        }
        XCTAssertGreaterThanOrEqual(frames, 18)
        XCTAssertLessThanOrEqual(frames, 22)
    }

    func testTurnedRoundItStartsFromWhereItIs() {
        scroll(600)
        scroll(600)
        let there = chrome.fold
        XCTAssertGreaterThan(there, 0)
        XCTAssertLessThan(there, 1)
        scroll(-4)
        XCTAssertEqual(chrome.fold, there - 4 / 112, accuracy: 0.001, "the rest of the flick had to be undone first")
    }

    func testItSettlesWhereTheScrollWasGoing() {
        scroll(200)
        chrome.follow(.rest, now: now)
        XCTAssertTrue(chrome.folded)

        chrome.unfold(animated: false)
        scroll(30)
        chrome.follow(.rest, now: now)
        XCTAssertFalse(chrome.folded)
    }

    func testOpenedItForgetsTheFlick() {
        scroll(600)
        chrome.unfold(animated: false)
        XCTAssertEqual(chrome.fold, 0)
        chrome.follow(.rest, now: now)
        XCTAssertFalse(chrome.folded)
        XCTAssertEqual(chrome.fold, 0)
    }

    /// The page is told of the open bar as soon as it sets off to open.
    func testThePageHearsTheOpenBarAtOnce() {
        for _ in 0..<40 { scroll(4) }
        XCTAssertEqual(chrome.cover, 1, accuracy: 0.001)
        scroll(-4)
        XCTAssertEqual(chrome.cover, 0)
        XCTAssertGreaterThan(chrome.fold, 0.9)
    }

    /// However a tab comes to the front, the bar is open over it: the one
    /// before it closed, too.
    func testAnotherTabInFrontOpensTheBar() throws {
        let id = UUID()
        let browser = Browser(profile: id)
        defer {
            browser.retire()
            Profiles.erase(id)
        }
        browser.open(try XCTUnwrap(URL(string: "https://one.example/")))
        browser.open(try XCTUnwrap(URL(string: "https://two.example/")))
        let front = try XCTUnwrap(browser.active)
        browser.chrome.follow(.by(600), now: 100)
        XCTAssertGreaterThan(browser.chrome.fold, 0)
        browser.close(front)
        XCTAssertNotNil(browser.active)
        XCTAssertNotEqual(browser.activeID, front.id)
        XCTAssertEqual(browser.chrome.fold, 0)
    }

    /// A page still rolling when the field came up leaves the bar alone, and
    /// a bar caught part way is open again under the field.
    func testAPageRollingUnderTheFieldDoesntFoldTheBar() throws {
        let id = UUID()
        let browser = Browser(profile: id)
        defer {
            browser.retire()
            Profiles.erase(id)
        }
        browser.open(try XCTUnwrap(URL(string: "https://one.example/")))
        let tab = try XCTUnwrap(browser.active)
        tab.scrolled?(.by(600))
        XCTAssertGreaterThan(browser.chrome.fold, 0)
        browser.edit()
        tab.scrolled?(.by(600))
        XCTAssertEqual(browser.chrome.fold, 0)
        browser.dismiss()
        tab.scrolled?(.by(600))
        XCTAssertGreaterThan(browser.chrome.fold, 0)
    }
}
