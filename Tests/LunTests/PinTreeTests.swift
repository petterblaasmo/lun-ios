import XCTest
@testable import Lun

/// The Mac's pin folders as the iPhone reads them (PinTree.swift): which
/// pins are squares, and how the rows sit in folders.
final class PinTreeTests: XCTestCase {
    private func row(_ id: UUID = UUID(), in folder: UUID? = nil) -> PinTree.Pin {
        PinTree.Pin(id: id, listed: true, folder: folder)
    }

    private func square(_ id: UUID = UUID(), in folder: UUID? = nil) -> PinTree.Pin {
        PinTree.Pin(id: id, listed: false, folder: folder)
    }

    private func folder(_ name: String, in parent: UUID? = nil, feed: String? = nil, above: [UUID]? = nil) -> PinFolderDef {
        PinFolderDef(id: UUID(), name: name, parent: parent, feed: feed.flatMap(URL.init(string:)), pinsAbove: above)
    }

    // MARK: squares

    func testSquaresOnlyIsSquaresAndNoRows() {
        let pins = [square(), square(), square()]
        let expected = PinTree.Built(squares: pins.map(\.id), rows: [])
        XCTAssertEqual(PinTree.build(pins: pins, folders: []), expected)
        XCTAssertEqual(PinTree.build(pins: pins, folders: [folder("Work")]), expected, "no empty folder under the squares")
    }

    func testASquareStaysASquareWhateverItsFolder() {
        let work = folder("Work")
        let pin = square(in: work.id), other = row()
        let built = PinTree.build(pins: [pin, other], folders: [work])
        XCTAssertEqual(built.squares, [pin.id])
        XCTAssertEqual(built.rows, [.folder(work, children: []), .pin(other.id)])
    }

    // MARK: rows and folders

    func testRowsSitInTheirFoldersNested() {
        let work = folder("Work")
        let docs = folder("Docs", in: work.id)
        let top = row(), inWork = row(in: work.id), inDocs = row(in: docs.id)
        let built = PinTree.build(pins: [top, inWork, inDocs], folders: [work, docs])
        XCTAssertEqual(built.squares, [])
        XCTAssertEqual(built.rows, [
            .folder(work, children: [.folder(docs, children: [.pin(inDocs.id)]), .pin(inWork.id)]),
            .pin(top.id),
        ])
    }

    func testAFolderStandsUnderTheLastOfItsPinsAbove() {
        let a = row(), b = row(), c = row()
        let first = folder("First", above: [a.id])
        let second = folder("Second", above: [b.id, UUID()])
        let built = PinTree.build(pins: [a, b, c], folders: [first, second])
        XCTAssertEqual(built.rows.map(\.id), [a.id, first.id, b.id, second.id, c.id])
    }

    func testAFolderIsNeverAboveTheFolderBeforeIt() {
        let a = row(), b = row()
        let first = folder("First", above: [b.id])
        let second = folder("Second", above: [a.id])
        let built = PinTree.build(pins: [a, b], folders: [first, second])
        XCTAssertEqual(built.rows.map(\.id), [a.id, b.id, first.id, second.id])
    }

    func testFoldersWithNoPinsAboveComeFirst() {
        let a = row(), b = row()
        let one = folder("One"), two = folder("Two")
        let built = PinTree.build(pins: [a, b], folders: [one, two])
        XCTAssertEqual(built.rows.map(\.id), [one.id, two.id, a.id, b.id])
    }

    func testAPinInAFolderThatIsGoneIsAtTheTop() {
        let pin = row(in: UUID())
        XCTAssertEqual(PinTree.build(pins: [pin], folders: []).rows, [.pin(pin.id)])
    }

    // MARK: folders that can't be trusted

    func testAFolderWhoseParentIsGoneIsAtTheTop() {
        let lost = folder("Lost", in: UUID())
        let pin = row()
        var expected = lost
        expected.parent = nil
        XCTAssertEqual(PinTree.build(pins: [pin], folders: [lost]).rows, [.folder(expected, children: []), .pin(pin.id)])
    }

    func testAFolderHoldingItselfIsAtTheTop() {
        var me = folder("Me")
        me.parent = me.id
        XCTAssertEqual(PinTree.sanitized([me]).first?.parent, nil)
    }

    func testALoopIsCut() {
        var a = folder("A"), b = folder("B")
        a.parent = b.id
        b.parent = a.id
        let sane = PinTree.sanitized([a, b])
        XCTAssertTrue(sane.contains { $0.parent == nil }, "one of the two is at the top")
        let built = PinTree.build(pins: [row(in: UUID())], folders: [a, b])
        XCTAssertEqual(built.rows.count, 2)
        guard case .folder(_, let children) = built.rows.first else { return XCTFail("a folder") }
        XCTAssertEqual(children.count, 1, "the other inside it")
    }

    func testASecondFolderWithTheSameIDIsLeftOut() {
        let work = folder("Work")
        var again = work
        again.name = "Again"
        XCTAssertEqual(PinTree.sanitized([work, again]), [work])
    }

    // MARK: live folders

    func testALiveFolderHoldsNothing() {
        let live = folder("News", feed: "https://example.com/feed.xml")
        let inside = folder("Inside", in: live.id)
        let pin = row(in: live.id)
        let built = PinTree.build(pins: [pin], folders: [live, inside])
        var top = inside
        top.parent = nil
        XCTAssertEqual(built.rows, [.live(live), .folder(top, children: []), .pin(pin.id)])
    }

    // MARK: lines

    func testLinesShowWhatAnOpenFolderHolds() {
        let work = folder("Work")
        let docs = folder("Docs", in: work.id)
        let inWork = row(in: work.id), inDocs = row(in: docs.id), top = row()
        let rows = PinTree.build(pins: [inWork, inDocs, top], folders: [work, docs]).rows

        let closed = PinTree.lines(rows, open: [])
        XCTAssertEqual(closed.map(\.id), [work.id, top.id])
        XCTAssertEqual(closed.first?.kind, .folder(work, open: false))

        let open = PinTree.lines(rows, open: [work.id, docs.id])
        XCTAssertEqual(open.map(\.id), [work.id, docs.id, inDocs.id, inWork.id, top.id])
        XCTAssertEqual(open.map(\.depth), [0, 1, 2, 1, 0])

        let onlyInner = PinTree.lines(rows, open: [docs.id])
        XCTAssertEqual(onlyInner.map(\.id), [work.id, top.id], "inside a closed folder, nothing shows")
    }

    // MARK: what comes from the Mac

    func testFoldersReadLenientlyWithTheMacsOwnFields() throws {
        let id = UUID(), parent = UUID(), pin = UUID()
        let json = """
        [{"id":"\(id)","name":"Work","parent":"not an id","collapsed":true,"items":[],"later":1},
         {"id":"\(parent)","name":"News","feed":"https://example.com/feed.xml","pinsAbove":[]},
         {"id":"\(pin)","name":"Docs","parent":null,"pinsAbove":["\(id)"]}]
        """
        let folders = try JSONDecoder().decode([PinFolderDef].self, from: Data(json.utf8))
        XCTAssertEqual(folders.map(\.name), ["Work", "News", "Docs"])
        XCTAssertNil(folders[0].parent)
        XCTAssertEqual(folders[1].feed?.absoluteString, "https://example.com/feed.xml")
        XCTAssertTrue(folders[1].isLive)
        XCTAssertNil(folders[1].pinsAbove, "none above is above every pin")
        XCTAssertEqual(folders[2].pinsAbove, [id])
    }

    func testAPinsListedAndFolderReadAsNilWhenNullOrMissing() throws {
        let folder = UUID()
        let json = """
        [{"id":"\(UUID())","letter":"A","home":"https://a.example/","title":"A","listed":true,"folder":"\(folder)"},
         {"id":"\(UUID())","letter":"B","home":"https://b.example/","title":"B","listed":null,"folder":null},
         {"id":"\(UUID())","letter":"C","home":"https://c.example/","title":"C"}]
        """
        let defs = try JSONDecoder().decode([PinDef].self, from: Data(json.utf8))
        XCTAssertEqual(defs[0].listed, true)
        XCTAssertEqual(defs[0].folder, folder)
        XCTAssertNil(defs[1].listed)
        XCTAssertNil(defs[1].folder)
        XCTAssertNil(defs[2].listed)
        XCTAssertNil(defs[2].folder)
    }
}
