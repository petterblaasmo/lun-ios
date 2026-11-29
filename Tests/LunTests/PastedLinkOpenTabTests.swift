import XCTest
@testable import Lun

/// A whole address typed or pasted into the field finds the tab that has
/// that page, tracking tags or not, on either side. On the matching alone
/// (CleanLink.pageTyped), which is what the field's list, Go and Paste and
/// go ask: the paths of the open tabs it says yes to.
final class PastedLinkOpenTabTests: XCTestCase {
    private let site = "https://example.com"

    private func tabs(_ paths: [String], answeringTo typed: String) -> [String] {
        let isPage = CleanLink.pageTyped(typed)
        return paths.filter { isPage(URL(string: site + $0)) }
    }

    func testALinkPastedWithTrackingTagsFindsItsOpenTab() {
        let open = ["/article?id=5", "/other"]
        let pasted = site + "/article?utm_source=news&id=5&fbclid=IwAR2xYz&utm_medium=mail"

        XCTAssertEqual(tabs(open, answeringTo: pasted), ["/article?id=5"])
        // Without the scheme, as an address is often typed.
        XCTAssertEqual(tabs(open, answeringTo: "example.com/article?id=5&gclid=abc"), ["/article?id=5"])
        // As it comes out of the clipboard.
        XCTAssertEqual(tabs(open, answeringTo: " " + pasted + "\n"), ["/article?id=5"])
    }

    func testACleanLinkFindsTheTabOpenWithTrackingTags() {
        let open = ["/article?id=5&utm_campaign=spring", "/other"]

        XCTAssertEqual(tabs(open, answeringTo: site + "/article?id=5"), ["/article?id=5&utm_campaign=spring"])
    }

    func testAnotherPageIsNotTheOneTyped() {
        let open = ["/article?id=5", "/article#notes"]

        // What the page needs to be the page is kept: another id is another page.
        XCTAssertTrue(tabs(open, answeringTo: site + "/article?id=6&utm_source=news").isEmpty)
        // A link to a part of a page is no reason to go to a tab elsewhere on it.
        XCTAssertTrue(tabs(open, answeringTo: site + "/article?id=5#comments").isEmpty)
        XCTAssertEqual(tabs(open, answeringTo: site + "/article?utm_source=news#notes"), ["/article#notes"])
        // And the other way: the page, wherever its tab has got to.
        XCTAssertEqual(tabs(open, answeringTo: site + "/article"), ["/article#notes"])
        // The case of the site is not the page's; the case of the path is.
        XCTAssertEqual(tabs(open, answeringTo: "HTTPS://Example.COM/article?id=5"), ["/article?id=5"])
        XCTAssertTrue(tabs(open, answeringTo: site + "/Article?id=5").isEmpty)
        // Another scheme is another page.
        XCTAssertTrue(tabs(open, answeringTo: "http://example.com/article?id=5").isEmpty)
    }

    func testTheHomePageWithOrWithoutItsSlash() {
        XCTAssertEqual(tabs(["/", "/other"], answeringTo: "example.com"), ["/"])
        XCTAssertEqual(tabs(["", "/other"], answeringTo: site + "/?utm_source=news"), [""])
    }

    func testWordsAreNotAnAddress() {
        let open = ["/article?id=5", "/other", "/article/more"]

        // Words, and the start of an address, are for the field's own
        // matching: only the page typed whole is that page.
        XCTAssertTrue(tabs(open, answeringTo: "article").isEmpty)
        XCTAssertTrue(tabs(open, answeringTo: "utm_source").isEmpty)
        XCTAssertTrue(tabs(open, answeringTo: "example article").isEmpty)
        XCTAssertTrue(tabs(open, answeringTo: "").isEmpty)
        XCTAssertTrue(tabs(open, answeringTo: "example.com/article").isEmpty)
        XCTAssertEqual(tabs(open, answeringTo: "example.com/article/more"), ["/article/more"])
    }
}
