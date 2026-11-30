import XCTest
@testable import Lun

final class EngineTests: XCTestCase {
    private let google = Engine.google.template(custom: "")

    func testACustomEngineSuggestsFromItsOwnAddressAlone() {
        XCTAssertNil(Engine.custom.suggestions(for: "swift"), "none given: nothing is sent")
        XCTAssertEqual(Engine.custom.suggestions(for: "swift ui", custom: "https://example.com/ac?q=%s")?.absoluteString,
                       "https://example.com/ac?q=swift%20ui")
        XCTAssertEqual(Engine.custom.suggestions(for: "swift", custom: "  example.com/ac?q={searchTerms} ")?.absoluteString,
                       "https://example.com/ac?q=swift", "as copied from another browser")
        XCTAssertNil(Engine.custom.suggestions(for: "swift", custom: "http://example.com/ac?q=%s"), "never in the clear")
        XCTAssertNil(Engine.custom.suggestions(for: "swift", custom: "https://example.com/ac"), "nowhere for the words")
        XCTAssertNotNil(Engine.google.suggestions(for: "swift", custom: "https://example.com/ac?q=%s"))
    }

    func testWordsAreEscapedIntoTheTemplate() {
        XCTAssertEqual(
            Engine.url(for: " swift & c++ ", template: google)?.absoluteString,
            "https://www.google.com/search?q=swift%20%26%20c%2B%2B"
        )
        XCTAssertNil(Engine.url(for: "   ", template: google), "nothing to search for")
    }

    func testAResultsPageGivesItsWordsBack() throws {
        func words(_ address: String) throws -> String? {
            Engine.words(in: try XCTUnwrap(URL(string: address)), custom: "")
        }
        XCTAssertEqual(try words("https://www.google.com/search?q=swift+ui&hl=en"), "swift ui")
        XCTAssertEqual(try words("https://www.google.no/search?q=swift"), "swift", "Google's other domains")
        XCTAssertEqual(try words("https://duckduckgo.com/?q=c%2B%2B"), "c++", "a plus that was typed stays one")
        XCTAssertNil(try words("https://www.google.com/maps?q=oslo"), "another page of the same site")
        XCTAssertNil(try words("https://example.com/search?q=swift"))
        XCTAssertNil(try words("https://www.google.com/search?q="))
    }

    func testEveryEngineReadsBackWhatItWasAsked() throws {
        for engine in Engine.allCases where engine != .custom {
            let url = try XCTUnwrap(Engine.url(for: "two words", template: engine.template(custom: "")), engine.title)
            XCTAssertEqual(Engine.words(in: url, custom: ""), "two words", engine.title)
        }
    }

    func testASearchAddressOfOnesOwnNeedsAPlaceForTheWords() {
        XCTAssertTrue(Engine.accepts("https://example.com/find?q=%s"))
        XCTAssertFalse(Engine.accepts("https://example.com/find"), "nowhere to put the words")
        XCTAssertFalse(Engine.accepts("ftp://example.com/?q=%s"))
        XCTAssertFalse(Engine.accepts("https://%s.example.com/"), "the words would choose the site")
    }

    func testASearchAddressThatIsNotOneFallsBackToTheStandardEngine() {
        XCTAssertEqual(Engine.custom.template(custom: " https://example.com/?q=%s "), "https://example.com/?q=%s")
        XCTAssertEqual(Engine.custom.template(custom: "example"), google)
        XCTAssertEqual(Engine.custom.name(custom: "https://www.example.com/?q=%s"), "example.com")
        XCTAssertEqual(Engine.custom.name(custom: ""), "Google")
    }

    func testSuggestionsAreReadInBothShapes() {
        let open = Data(#"["sw", ["swift", "sweden"]]"#.utf8)
        XCTAssertEqual(Engine.parseSuggestions(open), ["swift", "sweden"])
        let qwant = Data(#"{"status": "success", "data": {"items": [{"value": "swift"}, {"value": "sweden"}]}}"#.utf8)
        XCTAssertEqual(Engine.parseSuggestions(qwant), ["swift", "sweden"])
        XCTAssertEqual(Engine.parseSuggestions(Data("not json".utf8)), [])
    }

    func testSuggestionsAreAskedOfTheEngineItself() {
        XCTAssertEqual(
            Engine.duckduckgo.suggestions(for: "a b")?.absoluteString,
            "https://duckduckgo.com/ac/?type=list&q=a%20b"
        )
        XCTAssertNil(Engine.custom.suggestions(for: "a b"))
    }
}
