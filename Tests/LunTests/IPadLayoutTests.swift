import XCTest
@testable import Lun

/// The sizes an iPad gives the app (whole screen, Split View, Stage Manager)
/// and what each makes of them; an iPhone's sizes stay as they were.
final class IPadLayoutTests: XCTestCase {
    func testCardColumnsFollowTheWidth() {
        // An iPhone 17 Pro Max's tabs: 440 less 14 either side.
        XCTAssertEqual(Sheet.columns(across: 412, gap: 12), 2)
        // A third of an iPad in Split View, and Slide Over.
        XCTAssertEqual(Sheet.columns(across: 292, gap: 12), 2)
        // An iPad mini held upright beside the sidebar.
        XCTAssertEqual(Sheet.columns(across: 744 - 264 - 28, gap: 12), 2)
        // An iPad Pro 13-inch upright beside the sidebar, and without it.
        XCTAssertEqual(Sheet.columns(across: 1032 - 264 - 28, gap: 12), 4)
        XCTAssertEqual(Sheet.columns(across: 1032 - 28, gap: 12), 5)
        // The same iPad on its side, without the sidebar.
        XCTAssertEqual(Sheet.columns(across: 1376 - 28, gap: 12), 7)
    }

    func testTheSidebarComesWithRoom() {
        // Whole iPad screens, either way up.
        XCTAssertTrue(Shell.roomy(CGSize(width: 744, height: 1133)))
        XCTAssertTrue(Shell.roomy(CGSize(width: 1376, height: 1032)))
        // Half of a 13-inch iPad on its side.
        XCTAssertFalse(Shell.roomy(CGSize(width: 684, height: 1032)))
        // A third, and an iPhone either way up.
        XCTAssertFalse(Shell.roomy(CGSize(width: 375, height: 1032)))
        XCTAssertFalse(Shell.roomy(CGSize(width: 440, height: 956)))
        XCTAssertFalse(Shell.roomy(CGSize(width: 956, height: 440)))
    }

    func testTheBarStopsGrowingOnlyOnAnIPad() {
        XCTAssertEqual(Metrics.bar(pad: true), 640)
        XCTAssertEqual(Metrics.bar(pad: false), .infinity)
    }

    func testWindowButtonsRoomIsWhatTheCornerAddsToTheSafeArea() {
        // A phone: the corner and the safe area agree.
        XCTAssertEqual(WindowControls.room(leading: 0, plain: 0, top: 62, plainTop: 62), 0)
        // An iPad window filling the screen, as measured on the 13-inch:
        // its buttons up with the clock, and only the screen's rounding.
        XCTAssertEqual(WindowControls.room(leading: 9.5, plain: 0, top: 32, plainTop: 32), 0)
        // A 635-point window, measured on the same iPad: its buttons in
        // the corner of the content.
        XCTAssertEqual(WindowControls.room(leading: 66, plain: 0, top: 75, plainTop: 32), 66)
        // Never less than nothing.
        XCTAssertEqual(WindowControls.room(leading: 0, plain: 20, top: 75, plainTop: 32), 0)
    }

    // MARK: the Mac's pin folders (PinTree.swift)

    @MainActor func testASquaresOnlySpaceDrawsItsPinsAsBefore() {
        // The Mac's pins with no row among them, one of them saying a
        // folder: all squares, in rows as before, nothing under them.
        let tabs = (0..<5).map { _ in Tab() }
        for (index, tab) in tabs.enumerated() {
            tab.pin = "\(index)"
            tab.pinID = UUID()
            tab.pinFolder = index == 0 ? UUID() : nil
        }
        XCTAssertFalse(tabs.contains(where: \.isPinRow), "a folder alone doesn't make a row")
        XCTAssertEqual(Sheet.rows(of: tabs).map(\.count), [3, 2])
        XCTAssertEqual(Sheet.rows(of: Array(tabs.prefix(4))).map(\.count), [4], "at most four to a row")
        let pins = tabs.map { PinTree.Pin(id: $0.pinID ?? UUID(), listed: $0.isPinRow, folder: $0.pinFolder) }
        XCTAssertEqual(PinTree.build(pins: pins, folders: [PinFolderDef(id: UUID(), name: "Work")]).rows, [])
    }

    @MainActor func testTheMacsRowsAreLinesNotSquares() {
        let square = Tab(), row = Tab()
        square.pin = "S"
        square.pinID = UUID()
        row.pin = "R"
        row.pinID = UUID()
        row.pinListed = true
        XCTAssertFalse(square.isPinRow)
        XCTAssertTrue(row.isPinRow)
        row.pin = nil
        XCTAssertFalse(row.isPinRow, "unpinned, it is a tab")
    }

    func testFolderLevelsAreSetInFourteenPointsAtMostThreeTimes() {
        XCTAssertEqual((0...5).map(Sheet.PinRows.indent), [0, 14, 28, 42, 42, 42])
    }
}
