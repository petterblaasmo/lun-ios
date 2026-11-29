import XCTest
@testable import Lun

/// A new tab, then closed before any other tab was looked at, is back on
/// the tab it was made from: not on its neighbour at the end of the row.
/// Any other tab closed lands where it did.
@MainActor
final class CloseBackToWhereItWasMadeTests: XCTestCase {
    private let (a, b, c) = (UUID(), UUID(), UUID())

    func testANewTabClosedGoesBackToTheTabItWasMadeFrom() {
        // Made from the first tab, it stood at the end of the row.
        XCTAssertEqual(Browser.front(afterClosing: 3, among: [a, b, c], madeFrom: a), a)
        XCTAssertEqual(Browser.front(afterClosing: 3, among: [a, b, c], madeFrom: b), b)
    }

    func testMadeFromTheLastTabItGoesBackThereAsBefore() {
        XCTAssertEqual(Browser.front(afterClosing: 3, among: [a, b, c], madeFrom: c), c)
        XCTAssertEqual(Browser.front(afterClosing: 3, among: [a, b, c], madeFrom: nil), c)
    }

    func testTheTabItWasMadeFromClosedSinceTheNeighbourIsPicked() {
        XCTAssertEqual(Browser.front(afterClosing: 2, among: [b, c], madeFrom: a), c)
    }

    func testAnyOtherTabClosedGivesItsPlaceToTheNextOne() {
        XCTAssertEqual(Browser.front(afterClosing: 0, among: [b, c], madeFrom: nil), b)
        XCTAssertEqual(Browser.front(afterClosing: 1, among: [a, c], madeFrom: nil), c)
    }

    func testTheLastTabInTheRowClosedGivesItsPlaceToTheOneBefore() {
        XCTAssertEqual(Browser.front(afterClosing: 2, among: [a, b], madeFrom: nil), b)
    }

    func testTheOnlyTabClosedLeavesNoTabToComeForward() {
        XCTAssertNil(Browser.front(afterClosing: 0, among: [], madeFrom: nil))
        XCTAssertNil(Browser.front(afterClosing: 0, among: [], madeFrom: a))
    }
}
