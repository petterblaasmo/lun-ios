import XCTest
@testable import Lun

/// Only a few tabs have their page's picture in memory; the rest are read
/// back from disk when they are looked at.
@MainActor
final class PicturesTests: XCTestCase {
    private var tabs: [Tab] = []

    override func tearDown() async throws {
        for tab in tabs { tab.close() }
        tabs = []
    }

    private func tab(_ n: Int, private: Bool = false) -> Tab {
        let tab = Tab(isPrivate: `private`, key: "pictures-test-\(UUID().uuidString)")
        tab.restore(URL(string: "https://example.com/\(n)")!, title: "\(n)")
        tabs.append(tab)
        return tab
    }

    private func picture() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 300, height: 600), format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
        }
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<100 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTFail("never: \(what)")
    }

    func testARestoredTabReadsNoPictureUntilItIsWanted() async throws {
        let first = tab(1)
        first.keep(picture())
        let again = Tab(key: first.key)
        tabs.append(again)
        again.restore(URL(string: "https://example.com/1")!, title: "")
        XCTAssertNil(again.picture)
        again.needPicture()
        try await until("read back") { again.snapshot != nil }
    }

    func testOnlyTheLastFewAreKeptWhole() {
        let many = (0..<20).map { tab($0) }
        for tab in many { tab.keep(picture()) }
        XCTAssertEqual(many.filter { $0.snapshot != nil }.count, Pictures.whole)
        XCTAssertNotNil(many.last?.snapshot, "the last one taken stays")
        XCTAssertNil(many.first?.snapshot)
    }

    func testAPictureLetGoComesBackAtOnceWhenItsPageIsPicked() async throws {
        let many = (0..<10).map { tab($0) }
        for tab in many { tab.keep(picture()) }
        XCTAssertNil(many[0].snapshot)
        try await until("written and read") { many[0].pictureNow() != nil }
        XCTAssertNotNil(many[0].snapshot)
    }

    func testACardOnScreenKeepsAPictureItsOwnSize() async throws {
        let many = (0..<10).map { tab($0) }
        many[0].keep(picture())
        Pictures.shared.show(many[0], width: 100)
        for tab in many.dropFirst() { tab.keep(picture()) }
        XCTAssertNotNil(many[0].picture, "never empty while it is on screen")
        try await until("shrunk") { many[0].snapshot == nil }
        XCTAssertEqual(many[0].small?.cgImage?.width, 100)
    }

    func testAPrivatePictureIsNeverLostNorWrittenDown() async throws {
        let secret = tab(0, private: true)
        secret.keep(picture())
        for n in 1..<10 { tab(n).keep(picture()) }
        XCTAssertNotNil(secret.snapshot)
        Pictures.shared.letGo()
        try await until("shrunk") { secret.snapshot == nil }
        XCTAssertNotNil(secret.small)
        XCTAssertNil(Snapshots.read(secret.key))
    }
}
