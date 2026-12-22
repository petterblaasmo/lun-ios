import XCTest
@testable import Lun

/// The tree of bookmarks, changed without a copy lost or made twice.
@MainActor
final class BookmarkEditingTests: XCTestCase {
    private let page = Bookmark(title: "Page", url: "https://a.example/")
    private let other = Bookmark(title: "Other", url: "https://b.example/")
    private lazy var inner = Bookmark(title: "Inner", url: nil, children: [other])
    private lazy var outer = Bookmark(title: "Outer", url: nil, children: [inner])
    private lazy var roots = [page, outer]

    private func ids(_ nodes: [Bookmark]) -> [UUID] { Bookmarks.flat(nodes).map(\.id) }

    func testRenamedDeepInside() {
        let after = Bookmarks.changing(other.id, in: roots) { $0.title = "New" }
        XCTAssertEqual(Bookmarks.flat(after).map(\.title), ["Page", "Outer", "Inner", "New"])
        XCTAssertEqual(ids(after), ids(roots))
    }

    func testMovedIntoAFolderAndBackOut() {
        let there = Bookmarks.moving(page.id, to: inner.id, in: roots)
        XCTAssertEqual(ids(there), [outer.id, inner.id, other.id, page.id])
        XCTAssertEqual(Bookmarks.parent(of: page.id, in: there), inner.id)
        XCTAssertEqual(ids(Bookmarks.moving(page.id, to: nil, in: there)), [outer.id, inner.id, other.id, page.id])
        XCTAssertNil(Bookmarks.parent(of: page.id, in: Bookmarks.moving(page.id, to: nil, in: there)))
    }

    func testAFolderNeverGoesInsideItself() {
        XCTAssertEqual(Bookmarks.moving(outer.id, to: outer.id, in: roots), roots)
        XCTAssertEqual(Bookmarks.moving(outer.id, to: inner.id, in: roots), roots)
        XCTAssertEqual(Bookmarks.folders(in: roots, but: outer.id).count, 0, "nor is it offered")
    }

    func testMovedWhereItIsItKeepsItsPlace() {
        XCTAssertEqual(Bookmarks.moving(page.id, to: nil, in: roots), roots)
    }

    func testAFolderDeletedMeanwhileLosesNothing() {
        XCTAssertEqual(Set(ids(Bookmarks.moving(page.id, to: UUID(), in: roots))), Set(ids(roots)))
        let fresh = Bookmark(title: "Fresh", url: "https://c.example/")
        XCTAssertEqual(Bookmarks.adding(fresh, to: UUID(), in: roots).last, fresh)
        XCTAssertEqual(Bookmarks.adding(fresh, to: page.id, in: roots).last, fresh, "a page is no folder")
    }

    func testFoundInEveryFolderByNameOrAddress() {
        XCTAssertEqual(Bookmarks.matching("b.example OTH", in: roots), [other])
        XCTAssertEqual(Bookmarks.matching("nothing", in: roots), [])
    }

    /// The Mac reads a folder by its missing address.
    func testANewFolderIsWrittenAsTheMacWritesOne() throws {
        let data = try JSONEncoder().encode(Bookmark(title: "F", url: nil, children: []))
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), ["id", "title", "children"])
    }

    func testAnAddressLeftAloneStaysAsItWas() {
        XCTAssertEqual(BookmarkEditor.address("javascript:alert(1)", was: "javascript:alert(1)"), "javascript:alert(1)")
        XCTAssertEqual(BookmarkEditor.address("lun.example", was: "https://a.example/").flatMap { URL(string: $0)?.host() }, "lun.example")
        XCTAssertNil(BookmarkEditor.address("", was: "https://a.example/"))
    }
}
