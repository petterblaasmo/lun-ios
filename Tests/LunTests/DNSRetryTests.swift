import XCTest
import WebKit
@testable import Lun

/// A site that couldn't be found is tried again by itself: after 1, 3 and
/// 8 seconds while its tab is in front, never for a form or a POST, never
/// for an address that was only a guess at what was typed, and no more
/// once you go elsewhere. The Mac's DNSRetryTests, for the iPhone's tab.
@MainActor
final class DNSRetryTests: XCTestCase {
    private let site = URL(string: "https://slackmojis.com/")!

    // MARK: the policy

    func testBacksOffOneThreeEightThenStops() {
        XCTAssertEqual(DNSRetryPolicy.delays, [1, 3, 8])
        XCTAssertEqual(DNSRetryPolicy.delay(after: 0), 1)
        XCTAssertEqual(DNSRetryPolicy.delay(after: 1), 3)
        XCTAssertEqual(DNSRetryPolicy.delay(after: 2), 8)
        XCTAssertNil(DNSRetryPolicy.delay(after: 3))
        XCTAssertNil(DNSRetryPolicy.delay(after: 10))
    }

    func testOnlyLookupFailuresCount() {
        XCTAssertTrue(DNSRetryPolicy.isLookupFailure(NSURLErrorCannotFindHost))
        XCTAssertTrue(DNSRetryPolicy.isLookupFailure(NSURLErrorDNSLookupFailed))
        XCTAssertFalse(DNSRetryPolicy.isLookupFailure(NSURLErrorTimedOut))
        XCTAssertFalse(DNSRetryPolicy.isLookupFailure(NSURLErrorCannotConnectToHost))
        XCTAssertFalse(DNSRetryPolicy.isLookupFailure(NSURLErrorNotConnectedToInternet))
        XCTAssertFalse(DNSRetryPolicy.isLookupFailure(NSURLErrorCancelled))
    }

    func testAPlainGetOfAWebAddressIsRetried() {
        XCTAssertTrue(DNSRetryPolicy.mayRetry(site, method: "GET", form: false, guessed: false, known: false))
        XCTAssertTrue(DNSRetryPolicy.mayRetry(site, method: nil, form: false, guessed: false, known: false))
        XCTAssertTrue(DNSRetryPolicy.mayRetry(URL(string: "http://a.b.example.org/x?y")!, method: "get", form: false, guessed: false, known: false))
    }

    func testPostAndFormsAreNeverRetried() {
        XCTAssertFalse(DNSRetryPolicy.mayRetry(site, method: "POST", form: false, guessed: false, known: true))
        XCTAssertFalse(DNSRetryPolicy.mayRetry(site, method: "PUT", form: false, guessed: false, known: true))
        // A GET form sent, or sent again, is still a form.
        XCTAssertFalse(DNSRetryPolicy.mayRetry(site, method: "GET", form: true, guessed: false, known: true))
    }

    func testTyposAndNamesWithNoDotAreNotRetried() {
        // No dot: never a site the field takes, a machine's name on some network.
        XCTAssertFalse(DNSRetryPolicy.mayRetry(URL(string: "http://intranet/")!, method: "GET", form: false, guessed: false, known: true))
        XCTAssertFalse(DNSRetryPolicy.mayRetry(URL(string: "http://intranet./")!, method: "GET", form: false, guessed: false, known: true))
        // Typed with no scheme to a site never visited: a typo, most likely.
        XCTAssertFalse(DNSRetryPolicy.mayRetry(URL(string: "https://gogle.cmo/")!, method: "GET", form: false, guessed: true, known: false))
        // The same guess at a site you've been to is worth another go.
        XCTAssertTrue(DNSRetryPolicy.mayRetry(site, method: "GET", form: false, guessed: true, known: true))
        // Not the web.
        XCTAssertFalse(DNSRetryPolicy.mayRetry(URL(string: "ftp://files.example.com/")!, method: "GET", form: false, guessed: false, known: true))
    }

    // MARK: a tab's tries

    final class Counter { var loads: [URL] = []; var inSight = true }

    /// A private tab, so nothing of it is kept, whose tries are counted
    /// and not made.
    private func tab(inSight: Bool = true) -> (Tab, DNSRetry, Counter) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let tab = Tab(configuration: configuration, isPrivate: true)
        let retry = tab.dnsRetry
        let counter = Counter()
        counter.inSight = inSight
        retry.sight = { _ in counter.inSight }
        retry.load = { _, url in counter.loads.append(url) }
        return (tab, retry, counter)
    }

    /// What Browser.failed does with a lookup failure. Whether the page
    /// says it is being tried again.
    @discardableResult
    private func fail(_ tab: Tab, _ url: URL, known: Bool = false) -> Bool {
        let again = tab.dnsRetry.failed(url) { _ in known }
        tab.failure = Tab.Failure(url: url, reason: again ? "trying" : "gave up")
        return again
    }

    func testTriesThreeTimesWithBackoffThenGivesUp() {
        let (tab, retry, counter) = tab()
        retry.going(to: site, method: "GET", form: false)
        XCTAssertTrue(fail(tab, site))
        XCTAssertEqual(retry.nextWait, 1)
        XCTAssertTrue(retry.pending)
        for (n, wait) in [(1, 3.0), (2, 8.0)] {
            retry.fire()
            XCTAssertEqual(counter.loads.count, n)
            XCTAssertTrue(retry.flying, "its page stays up until the try is answered")
            retry.going(to: site, method: "GET", form: false)   // the try itself
            XCTAssertTrue(fail(tab, site))
            XCTAssertFalse(retry.flying)
            XCTAssertEqual(retry.nextWait, wait)
        }
        retry.fire()
        XCTAssertEqual(counter.loads, [site, site, site], "the address that failed, each time")
        retry.going(to: site, method: "GET", form: false)
        XCTAssertFalse(fail(tab, site), "the error page, with its reason")
        XCTAssertEqual(tab.failure?.reason, "gave up")
        XCTAssertNil(retry.nextWait)
        XCTAssertFalse(retry.pending)
        XCTAssertEqual(retry.done, 3)
        // Try Again, by hand, after that: no more tries of its own.
        retry.going(to: site, method: "GET", form: false)
        XCTAssertFalse(fail(tab, site))
        XCTAssertEqual(counter.loads.count, 3)
    }

    func testAPageThatArrivesEndsTheTries() {
        let (tab, retry, counter) = tab()
        fail(tab, site)
        XCTAssertTrue(retry.pending)
        // The page came (Browser's didCommit).
        retry.stop()
        tab.failure = nil
        XCTAssertFalse(retry.pending)
        retry.fire()
        XCTAssertEqual(counter.loads.count, 0)
    }

    func testAPageNoLongerFailedIsNotTried() {
        let (tab, retry, counter) = tab()
        fail(tab, site)
        tab.failure = nil
        retry.fire()
        XCTAssertEqual(counter.loads.count, 0)
        XCTAssertFalse(retry.pending)
    }

    func testGoingElsewhereEndsTheTries() {
        let (tab, retry, counter) = tab()
        fail(tab, site)
        retry.going(to: URL(string: "https://example.com/")!, method: "GET", form: false)
        XCTAssertFalse(retry.pending)
        retry.fire()
        XCTAssertEqual(counter.loads.count, 0)
    }

    func testTryAgainByHandTakesTheWaitingTrysPlace() {
        let (tab, retry, counter) = tab()
        retry.going(to: site, method: "GET", form: false)
        fail(tab, site)
        XCTAssertTrue(retry.pending)
        // Try Again: the same address, loaded by the button.
        retry.going(to: site, method: "GET", form: false)
        XCTAssertFalse(retry.pending, "not made on top of the load in hand")
        retry.fire()
        XCTAssertEqual(counter.loads.count, 0)
        // That load failed too: the tries go on where they were.
        XCTAssertTrue(fail(tab, site))
        XCTAssertEqual(retry.done, 0)
        XCTAssertEqual(retry.nextWait, 1)
    }

    func testAPostIsNotTried() {
        let (tab, retry, counter) = tab()
        retry.going(to: site, method: "POST", form: true)
        XCTAssertFalse(fail(tab, site))
        XCTAssertFalse(retry.pending)
        retry.fire()
        XCTAssertEqual(counter.loads.count, 0)
    }

    func testATypedGuessIsTriedOnlyForASiteYouKnow() {
        let typo = URL(string: "https://gogle.cmo/")!
        let (tab, retry, _) = tab()
        retry.typedGuess(typo)
        retry.going(to: typo, method: "GET", form: false)
        XCTAssertFalse(fail(tab, typo, known: false))

        let (known, knownRetry, _) = self.tab()
        knownRetry.typedGuess(site)
        knownRetry.going(to: site, method: "GET", form: false)
        XCTAssertTrue(fail(known, site, known: true))
    }

    func testATabBehindWaitsToBeLookedAt() {
        let (tab, retry, counter) = tab(inSight: false)
        XCTAssertTrue(fail(tab, site))
        XCTAssertTrue(retry.waitingForSight)
        retry.fire()   // the time came, nobody looking
        XCTAssertEqual(counter.loads.count, 0)
        XCTAssertTrue(retry.waitingForSight)
        counter.inSight = true
        retry.shown()   // in front now (Browser's activeID)
        XCTAssertEqual(counter.loads.count, 1)
        XCTAssertFalse(retry.waitingForSight)
    }

    func testANetworkChangeTriesAtOnce() {
        let (tab, retry, counter) = tab()
        fail(tab, site)
        XCTAssertEqual(counter.loads.count, 0)
        DNSRetry.networkChanged()
        XCTAssertEqual(counter.loads.count, 1)
        XCTAssertFalse(retry.pending)
    }

    func testTheTimerFiresByItself() {
        let (tab, _, counter) = tab()
        fail(tab, site)
        let tried = expectation(description: "tried after a second")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            XCTAssertEqual(counter.loads.count, 1)
            tried.fulfill()
        }
        wait(for: [tried], timeout: 3)
    }

    func testAClosedTabIsNotTried() {
        let (tab, retry, counter) = tab()
        fail(tab, site)
        tab.close()
        XCTAssertFalse(retry.pending)
        retry.fire()
        XCTAssertEqual(counter.loads.count, 0)
    }
}
