import XCTest
@testable import Lun

/// window.close() from a page: it closes a tab a page opened (a sign-in
/// window, once done), and never one you opened yourself, or a pin.
@MainActor
final class SelfClosingTabTests: XCTestCase {
    func testATabYouOpenedStaysWhenItsPageClosesItself() {
        XCTAssertFalse(Browser.pageMayClose(openedByPage: false, pinned: false))
    }

    func testATabAPageOpenedClosesItself() {
        XCTAssertTrue(Browser.pageMayClose(openedByPage: true, pinned: false))
    }

    func testAPinStaysWhoeverOpenedIt() {
        XCTAssertFalse(Browser.pageMayClose(openedByPage: false, pinned: true), "a pin you opened")
        XCTAssertFalse(Browser.pageMayClose(openedByPage: true, pinned: true), "a page's window, pinned since")
    }
}
