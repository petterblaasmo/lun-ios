import XCTest
@testable import Lun

/// An untouched new tab, left for another tab, goes: it was only ever for
/// typing. A pin stays, as does a tab with a page in it.
@MainActor
final class DropUntouchedTabTests: XCTestCase {
    func testAnEmptyNewTabLeftForAnotherGoes() {
        XCTAssertTrue(Browser.dropsOnLeaving(blank: true, pinned: false, forItself: false))
    }

    func testATabWithAPageStays() {
        XCTAssertFalse(Browser.dropsOnLeaving(blank: false, pinned: false, forItself: false))
    }

    func testAnEmptyPinStays() {
        XCTAssertFalse(Browser.dropsOnLeaving(blank: true, pinned: true, forItself: false))
    }

    func testPickingTheSameTabKeepsIt() {
        XCTAssertFalse(Browser.dropsOnLeaving(blank: true, pinned: false, forItself: true))
    }
}
