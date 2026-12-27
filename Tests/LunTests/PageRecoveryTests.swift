import WebKit
import XCTest
@testable import Lun

/// A page whose process ended comes back, unless it ends it every time.
@MainActor
final class PageRecoveryTests: XCTestCase {
    private func browser() -> (Browser, UUID) {
        let id = UUID()
        return (Browser(profile: id), id)
    }

    func testTheThirdDeathInAMinuteIsTooMany() {
        var deaths = Deaths()
        let start = Date()
        XCTAssertFalse(deaths.tooMany(at: start))
        XCTAssertFalse(deaths.tooMany(at: start + 10))
        XCTAssertTrue(deaths.tooMany(at: start + 20))
        XCTAssertFalse(deaths.tooMany(at: start + 21), "trying again starts over")
    }

    func testDeathsFarApartAreNeverTooMany() {
        var deaths = Deaths()
        let start = Date()
        for n in 0..<10 { XCTAssertFalse(deaths.tooMany(at: start + Double(n) * 40)) }
    }

    func testAPageThatKeepsDyingSaysSo() throws {
        let (browser, id) = browser()
        defer { browser.retire(); Profiles.erase(id) }
        let tab = try XCTUnwrap(browser.active)
        tab.go(to: try XCTUnwrap(URL(string: "about:blank#dies")))
        for _ in 0..<2 { browser.webViewWebContentProcessDidTerminate(tab.web) }
        XCTAssertNil(tab.failure)
        browser.webViewWebContentProcessDidTerminate(tab.web)
        XCTAssertNotNil(tab.failure)
    }

    func testAPageOutOfSightWaitsToBeLookedAt() throws {
        let (browser, id) = browser()
        defer { browser.retire(); Profiles.erase(id) }
        let behind = try XCTUnwrap(browser.active)
        browser.open(try XCTUnwrap(URL(string: "about:blank")), private: false, behind: false)
        browser.webViewWebContentProcessDidTerminate(behind.web)
        XCTAssertTrue(behind.needsReload)
        browser.select(behind)
        XCTAssertFalse(behind.needsReload)
    }

    /// The process really ended, before and after there is a page.
    func testAPageKilledLoadsAgain() async throws {
        let (browser, id) = browser()
        defer { browser.retire(); Profiles.erase(id) }
        let page = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).html")
        try "<title>here</title>".write(to: page, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: page) }
        let tab = try XCTUnwrap(browser.active)
        tab.go(to: page)
        try await until { await self.answer(tab) == "here" }
        // Ended from here. WebKit's own _killWebContentProcess only asks for
        // it, and after enough other tests the simulator says no: the page
        // lives on, and there is nothing to bring back.
        try XCTSkipUnless(tab.web.responds(to: Selector(("_webProcessIdentifier"))))
        let process = try XCTUnwrap(tab.web.value(forKey: "_webProcessIdentifier") as? NSNumber).int32Value
        // Nought, and it would be this app that ended.
        guard process > 0 else { return XCTFail("the page has no process") }
        _ = try? await tab.web.evaluateJavaScript("document.title = 'old'")
        XCTAssertEqual(kill(process, SIGKILL), 0)
        try await until { await self.answer(tab) == "here" }
        XCTAssertNil(tab.failure)
    }

    func testAClosedTabIsNoLongerListenedTo() throws {
        let (browser, id) = browser()
        defer { browser.retire(); Profiles.erase(id) }
        let tab = try XCTUnwrap(browser.active)
        XCTAssertFalse(tab.bag.isEmpty)
        browser.passingVeils[tab.id] = []
        browser.close(tab)
        XCTAssertTrue(tab.bag.isEmpty)
        XCTAssertNil(browser.passingVeils[tab.id])
    }

    private func answer(_ tab: Tab) async -> String? {
        try? await tab.web.evaluateJavaScript("document.title") as? String
    }

    private func until(_ done: () async -> Bool) async throws {
        for _ in 0..<100 {
            if await done() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("not within ten seconds")
    }
}
