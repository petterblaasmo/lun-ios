import XCTest
@testable import Lun

// The stronger lists' filter syntax as WebKit content rules (Filters.swift).
final class FiltersTests: XCTestCase {
    private func trigger(_ rule: Filters.Rule) -> [String: Any] { rule["trigger"] as? [String: Any] ?? [:] }
    private func action(_ rule: Filters.Rule) -> [String: Any] { rule["action"] as? [String: Any] ?? [:] }

    func testEachKindOfLineLandsWhereItBelongs() {
        let converted = Filters.convert(["""
        ! a comment
        [Adblock Plus 2.0]
        ||ads.example.com^
        @@||ads.example.com/ok.js
        ##.ad-banner
        0.0.0.0 tracker.example.net
        """])
        XCTAssertEqual(converted.blocks.count, 2, "the filter and the hosts line")
        XCTAssertEqual(converted.exceptions.count, 1)
        XCTAssertEqual(converted.hiding.count, 1)
        XCTAssertTrue(converted.blocks.allSatisfy { action($0)["type"] as? String == "block" })
        XCTAssertEqual(action(converted.exceptions[0])["type"] as? String, "ignore-previous-rules")
        XCTAssertEqual(action(converted.hiding[0])["type"] as? String, "css-display-none")
    }

    func testARuleWithNoTypeNeverStopsAPageSomeoneOpened() throws {
        // It reaches frames, where ads come in, and so pages too: the rule
        // after the blocks lets a page opened at the top through again.
        let piece = try XCTUnwrap(Filters.lists(Filters.convert(["||ads.example.com^"])).first)
        let block = try XCTUnwrap(piece.firstIndex { action($0)["type"] as? String == "block" })
        let allow = try XCTUnwrap(piece.firstIndex {
            action($0)["type"] as? String == "ignore-previous-rules"
                && trigger($0)["load-context"] as? [String] == ["top-frame"]
                && trigger($0)["resource-type"] as? [String] == ["document"]
        })
        XCTAssertLessThan(block, allow)
    }

    func testAHostsLineIsItsHost() {
        XCTAssertEqual(Filters.hostsLine("0.0.0.0 tracker.example.net"), "tracker.example.net")
        XCTAssertEqual(Filters.hostsLine("127.0.0.1 ads.example.com # note"), "ads.example.com")
        XCTAssertNil(Filters.hostsLine("# just a comment"))
    }

    func testEveryPieceEndsWithEveryException() {
        var converted = Filters.Converted()
        converted.blocks = (0..<10).map { ["trigger": ["url-filter": "x\($0)"], "action": ["type": "block"]] }
        converted.exceptions = [["trigger": ["url-filter": "ok"], "action": ["type": "ignore-previous-rules"]]]
        let pieces = Filters.lists(converted, limit: 6)
        XCTAssertGreaterThan(pieces.count, 1, "cut to fit the limit")
        for piece in pieces {
            XCTAssertLessThanOrEqual(piece.count, 6)
            XCTAssertEqual(piece.last.flatMap { action($0)["type"] as? String }, "ignore-previous-rules")
        }
    }
}
