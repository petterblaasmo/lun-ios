import XCTest
@testable import Lun

/// The bookmarks as they were, before sync takes some away.
final class KeptBookmarksTests: XCTestCase {
    private var folder = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("kept-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    private func site(_ name: String) -> Bookmark { Bookmark(title: name, url: "https://\(name).example/") }

    private func keep(_ list: [Bookmark], losing: [Bookmark], _ second: Double) -> Bool {
        KeptBookmarks.keep(list, losing: losing, in: folder, now: Date(timeIntervalSinceReferenceDate: 800_000_000 + second))
    }

    func testTheListIsReadBackAsItWas() throws {
        let marks = [site("a"), Bookmark(title: "Reading", url: nil, children: [site("b")])]
        XCTAssertTrue(keep(marks, losing: [marks[0]], 0))
        let file = try XCTUnwrap(KeptBookmarks.files(in: folder).first)
        XCTAssertEqual(try JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: file)), marks)
        // The next to go is in that file already, wherever it is there.
        XCTAssertTrue(keep([marks[1]], losing: marks[1].children!, 1))
        XCTAssertEqual(KeptBookmarks.files(in: folder), [file])
    }

    func testTheLastFiveStayAndNothingElseIsTouched() throws {
        for other in ["bookmarks.json", "sync.json"] { try Data("[]".utf8).write(to: folder.appendingPathComponent(other)) }
        // Two in one second, and five in the next.
        for n in 1...7 { XCTAssertTrue(keep([site("x\(n)")], losing: [site("x\(n)")], n < 3 ? 0 : 1)) }
        let left = try KeptBookmarks.files(in: folder).map { try JSONDecoder().decode([Bookmark].self, from: Data(contentsOf: $0))[0].title }
        XCTAssertEqual(left, ["x7", "x6", "x5", "x4", "x3"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 7)
    }

    func testNowhereToPutItIsSaid() {
        XCTAssertFalse(KeptBookmarks.keep([site("a")], losing: [site("a")], in: folder.appendingPathComponent("gone")))
    }
}
