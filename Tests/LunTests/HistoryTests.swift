import XCTest
@testable import Lun

// Only what History answers without recording: a visit is written to the
// app's own history file, and a test has no business in it.
@MainActor
final class HistoryTests: XCTestCase {
    private func place(_ key: String) throws -> Suggestion {
        Suggestion(key: key, title: "", url: try XCTUnwrap(URL(string: "https://" + key)))
    }

    func testTypingIsFinishedFromTheFirstPlaceThatStartsWithIt() throws {
        let history = History()
        let options = [try place("news.example.com"), try place("github.com"), try place("gitlab.com")]
        XCTAssertEqual(history.completion(for: "gi", among: options), "thub.com")
        XCTAssertEqual(history.completion(for: "GitL", among: options), "ab.com", "capitals do not matter")
    }

    func testOneLetterOrAWholeAddressIsNotFinished() throws {
        let history = History()
        let options = [try place("github.com")]
        XCTAssertNil(history.completion(for: "g", among: options), "one letter says too little")
        XCTAssertNil(history.completion(for: "github.com", among: options), "nothing left to add")
        XCTAssertNil(history.completion(for: "hub", among: options), "only from the start")
    }

    func testAnOpenTabAndASearchAreNotTheSamePlace() throws {
        var tab = try place("example.com")
        tab.tab = UUID()
        var search = try place("example.com")
        search.search = true
        XCTAssertEqual(try place("example.com").id, "example.com")
        XCTAssertEqual(tab.id, "tab:example.com")
        XCTAssertEqual(search.id, "search:example.com")
    }
}
