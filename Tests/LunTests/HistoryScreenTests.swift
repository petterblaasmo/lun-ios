import XCTest
@testable import Lun

/// What the History screen lists, from a profile of the test's own.
@MainActor
final class HistoryScreenTests: XCTestCase {
    private let id = UUID()
    private var history: History!

    override func setUp() async throws { history = History(profile: id) }
    override func tearDown() async throws { Profiles.erase(id) }

    private func visit(_ address: String, _ title: String) throws {
        history.record(try XCTUnwrap(URL(string: address)), title: title)
    }

    func testAPageReadDoesNotBringItsSiteAlong() throws {
        try visit("https://news.example/one", "One")
        XCTAssertEqual(history.pages().map(\.key), ["news.example/one"])
        try visit("https://news.example/", "News")
        XCTAssertEqual(Set(history.pages().map(\.key)), ["news.example", "news.example/one"], "once seen itself, it's there")
    }

    func testNewestFirst() throws {
        try visit("https://a.example/", "A")
        try visit("https://b.example/", "B")
        try visit("https://a.example/", "A")
        XCTAssertEqual(history.pages().map(\.title), ["A", "B"])
    }

    func testEveryWordIsLookedForInTitleAndAddress() throws {
        try visit("https://food.example/soup", "Tomato soup")
        try visit("https://food.example/cake", "Carrot cake")
        XCTAssertEqual(history.pages(matching: "SOUP food").map(\.title), ["Tomato soup"])
        XCTAssertTrue(history.pages(matching: "soup cake").isEmpty)
    }

    func testAPageTakenOutTakesASiteNobodyVisited() throws {
        try visit("https://food.example/soup", "Tomato soup")
        try visit("https://food.example/cake", "Carrot cake")
        history.remove(page: "food.example/soup")
        XCTAssertTrue(history.visited(site: "food.example"))
        history.remove(page: "food.example/cake")
        XCTAssertFalse(history.visited(site: "food.example"))
        XCTAssertTrue(history.pages().isEmpty)
    }

    func testTakenOutItStaysOutAtTheNextLaunch() throws {
        try visit("https://a.example/", "A")
        try visit("https://b.example/", "B")
        history.remove(page: "a.example")
        history.flush()
        XCTAssertEqual(History(profile: id).pages().map(\.title), ["B"])
    }

    func testPagesFallIntoTheirDays() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/Oslo"))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 2, hour: 12)))
        let url = try XCTUnwrap(URL(string: "https://a.example"))
        let pages = [0.0, -3600, -13 * 3600].map { History.Page(key: "\($0)", title: "", url: url, last: noon + $0) }
        XCTAssertEqual(History.days(pages, calendar: calendar).map(\.pages.count), [2, 1])
    }
}
