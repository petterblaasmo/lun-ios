import XCTest
@testable import Lun

/// Looking for an open tab, and what's asked for from outside Lun.
@MainActor
final class TabSearchTests: XCTestCase {
    private let id = UUID()
    private var browser: Browser!

    override func setUp() async throws { browser = Browser(profile: id) }
    override func tearDown() async throws {
        browser.retire()
        Shortcuts.browser = nil
        Shortcuts.asked = nil
        Profiles.erase(id)
    }

    func testEveryWordInTheNameOrTheAddress() throws {
        let url = try XCTUnwrap(URL(string: "https://food.example/soup"))
        XCTAssertTrue(Browser.matches("SOUP tomato", title: "Tomato", address: url))
        XCTAssertFalse(Browser.matches("cake tomato", title: "Tomato", address: url))
        XCTAssertTrue(Browser.matches("cafe", title: "Café", address: nil), "accents don't matter")
        XCTAssertTrue(Browser.matches(" ", title: "Anything", address: nil), "nothing typed yet hides nothing")
    }

    func testTheIconHeldOpensAPrivateTabOnceThereIsABrowser() {
        Shortcuts.browser = nil
        Shortcuts.asked = .newPrivate
        Shortcuts.runAsked()
        XCTAssertEqual(Shortcuts.asked, .newPrivate, "waits for the browser")
        browser.settings = true
        Shortcuts.browser = browser
        Shortcuts.runAsked()
        XCTAssertNil(Shortcuts.asked)
        XCTAssertEqual(browser.active?.isPrivate, true)
        XCTAssertFalse(browser.settings)
    }

    func testARemedyIsDoneOnceAndTheWordGoes() {
        var done = 0
        browser.say("Blocked", remedy: .init(title: "Open") { done += 1 })
        browser.remedied()
        browser.remedied()
        XCTAssertEqual(done, 1)
        XCTAssertNil(browser.toast)
    }

    func testAPlainWordHasNoButtonLeftFromTheLast() {
        browser.say("Blocked", remedy: .init(title: "Open") {})
        browser.say("Address copied")
        XCTAssertNil(browser.remedy)
    }
}
