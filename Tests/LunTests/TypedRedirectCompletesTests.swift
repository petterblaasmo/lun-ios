import XCTest
@testable import Lun

// An address typed that sends you to another site still finishes from its
// own first letters (twitter.com to x.com). The Mac's
// Tests/typed_redirect_completes.py, without the page: what History decides
// to keep, and that what it keeps finishes. Nothing is recorded here (see
// HistoryTests).
@MainActor
final class TypedRedirectCompletesTests: XCTestCase {
    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

    func testAnAddressThatSentYouToAnotherSiteIsKept() throws {
        XCTAssertTrue(History.keeps(typed: try url("https://twitter.com"), for: try url("https://x.com/home"), after: 2))
        XCTAssertTrue(History.keeps(typed: try url("http://localhost:8000"), for: try url("http://127.0.0.1:8000/home"), after: 2))
        XCTAssertFalse(
            History.keeps(typed: try url("https://wikipedia.org"), for: try url("https://www.wikipedia.org/"), after: 2),
            "www. is the same site, already kept by the page that came in"
        )
        XCTAssertTrue(History.keeps(typed: try url("https://wikipedia.org"), for: try url("https://en.m.wikipedia.org/"), after: 2))
    }

    func testAnAddressThatStayedOnItsSiteIsNotKeptTwice() throws {
        XCTAssertFalse(History.keeps(typed: try url("https://example.com"), for: try url("https://example.com/"), after: 1))
        XCTAssertFalse(History.keeps(typed: try url("http://example.com"), for: try url("https://example.com/welcome"), after: 1))
        XCTAssertFalse(History.keeps(typed: try url("https://Example.com"), for: try url("https://example.com/"), after: 1), "capitals do not matter")
    }

    func testOnlyThePageThatCameInSoonAfterIsItsPage() throws {
        let typed = try url("https://twitter.com")
        let landed = try url("https://x.com/home")
        XCTAssertTrue(History.keeps(typed: typed, for: landed, after: 29))
        XCTAssertFalse(History.keeps(typed: typed, for: landed, after: 30))
        XCTAssertFalse(History.keeps(typed: typed, for: landed, after: 3_600))
    }

    func testOnlyAWebAddressIsKept() throws {
        XCTAssertFalse(History.keeps(typed: try url("about:blank"), for: try url("https://x.com/"), after: 1))
        XCTAssertFalse(History.keeps(typed: try url("file:///tmp/a.html"), for: try url("https://x.com/"), after: 1))
    }

    func testItsFirstLettersFinishItAgain() throws {
        // What record keeps it under: the address as the field shows it.
        let typed = try url("https://twitter.com")
        let kept = Suggestion(key: Address.pretty(typed).lowercased(), title: "Home / X", url: typed)
        let went = Suggestion(key: "x.com/home", title: "Home / X", url: try url("https://x.com/home"))
        let history = History()
        XCTAssertEqual(history.completion(for: "tw", among: [went, kept]), "itter.com")
        XCTAssertNil(history.completion(for: "tw", among: [went]), "the site it went to alone never finished it")
    }
}
