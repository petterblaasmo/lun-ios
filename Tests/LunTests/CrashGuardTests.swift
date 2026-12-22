import XCTest
@testable import Lun

/// Things that ended the app and shouldn't have.
@MainActor
final class CrashGuardTests: XCTestCase {
    func testAPlaceTwiceInTheHistoryFileIsOnePlace() throws {
        let id = UUID()
        defer { Profiles.erase(id) }
        let one = #"{"url":"https://twice.example/","key":"twice.example","title":"","count":1,"last":1}"#
        try Data("[\(one),\(one)]".utf8).write(to: Profiles.history(id))
        XCTAssertTrue(History(profile: id).visited(site: "twice.example"))
    }

    func testTheLastPrivateTabClosedTakesTheLockWithIt() throws {
        let id = UUID()
        let browser = Browser(profile: id)
        defer { browser.retire(); Profiles.erase(id) }
        let first = try XCTUnwrap(browser.active)
        browser.open(try XCTUnwrap(URL(string: "about:blank")), private: true, behind: false)
        browser.close(first)
        browser.locked = true
        browser.close(browser.tabs[0])
        XCTAssertFalse(browser.locked)
    }

    /// The tests run unsigned, as a copy built with no team is.
    func testABuildWithoutTheContainerNeverTouchesIt() throws {
        try XCTSkipIf(CloudAccess.granted, "signed for the container")
        Sync.shared.erase()
        XCTAssertFalse(Sync.shared.isOn)
    }

    private func plist(_ inside: String) -> Data {
        Data("junk<?xml version=\"1.0\"?><plist version=\"1.0\"><dict>\(inside)</dict></plist>more".utf8)
    }

    func testTheContainerIsReadFromAProfileAndFromAProgram() {
        let mine = "<key>com.apple.developer.icloud-container-identifiers</key><array><string>iCloud.a</string></array>"
        XCTAssertTrue(CloudAccess.names("iCloud.a", in: plist(mine)))
        XCTAssertTrue(CloudAccess.names("iCloud.a", in: plist("<key>Entitlements</key><dict>\(mine)</dict>")))
        XCTAssertFalse(CloudAccess.names("iCloud.b", in: plist(mine)))
        XCTAssertFalse(CloudAccess.names("iCloud.a", in: plist("")))
        XCTAssertFalse(CloudAccess.names("iCloud.a", in: nil))
    }
}
