import XCTest
@testable import Lun

// Dark pages (Dusk.swift): which pages get the script, what a site's switch
// keeps, and how a picture of a page is read. Each test has defaults of its
// own, so nothing here reaches the app's.
@MainActor
final class DuskTests: XCTestCase {
    private var suite = ""
    private var store = UserDefaults.standard

    override func setUp() async throws {
        suite = "DuskTests." + UUID().uuidString
        store = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        store.removePersistentDomain(forName: suite)
    }

    /// On, and Lun dark: the only state in which anything is darkened.
    private func dusk() -> Dusk {
        let dusk = Dusk(store: store)
        dusk.on = true
        dusk.dark = true
        return dusk
    }

    func testHostsAreKeptWithoutWwwAndOnlyForTheWeb() {
        XCTAssertEqual(Dusk.host(of: URL(string: "https://www.Example.com/a?b")), "example.com")
        XCTAssertEqual(Dusk.host(of: URL(string: "http://news.ycombinator.com/")), "news.ycombinator.com")
        XCTAssertEqual(Dusk.host(of: URL(string: "https://www2.example.com")), "www2.example.com")
        XCTAssertNil(Dusk.host(of: URL(string: "about:blank")))
        XCTAssertNil(Dusk.host(of: URL(string: "file:///tmp/a.html")))
        XCTAssertNil(Dusk.host(of: nil))
    }

    func testOffByDefaultAndKeptUnderTheMacsKey() {
        XCTAssertFalse(Dusk(store: store).on)
        Dusk(store: store).on = true
        XCTAssertTrue(store.bool(forKey: "pages.dusk"))
        XCTAssertTrue(Dusk(store: store).on)
    }

    func testNothingWhileOffOrWhileLunIsLight() {
        let dusk = Dusk(store: store)
        dusk.saw("example.com", dark: false)
        dusk.dark = true
        XCTAssertFalse(dusk.wanted("example.com"), "off")
        XCTAssertNil(dusk.script(for: "example.com"))
        XCTAssertFalse(dusk.unsure("example.com"))
        dusk.on = true
        dusk.dark = false
        XCTAssertFalse(dusk.wanted("example.com"), "light")
        XCTAssertNil(dusk.script(for: "example.com", light: true))
        XCTAssertFalse(dusk.unsure("example.com"))
        XCTAssertEqual(dusk.update(for: "example.com"), Dusk.letGo)
    }

    func testAnUnknownSiteIsLookedAtBeforeItGetsAnything() {
        let dusk = dusk()
        XCTAssertTrue(dusk.unsure("example.com"))
        XCTAssertFalse(dusk.wanted("example.com"))
        XCTAssertNil(dusk.script(for: "example.com"))
        XCTAssertNotNil(dusk.script(for: "example.com", light: true), "seen light just now")
    }

    func testALightSiteIsDarkenedFromItsNextPageAndADarkOneNever() {
        let dusk = dusk()
        dusk.saw("example.com", dark: false)
        dusk.saw("en.wikipedia.org", dark: true)
        XCTAssertTrue(dusk.wanted("example.com"))
        XCTAssertFalse(dusk.unsure("example.com"))
        XCTAssertFalse(dusk.wanted("en.wikipedia.org"))
        XCTAssertTrue(dusk.unsure("en.wikipedia.org"), "known dark: each page only looked at, from outside")
        XCTAssertNil(dusk.script(for: "en.wikipedia.org"))
        XCTAssertEqual(dusk.update(for: "en.wikipedia.org"), Dusk.letGo)
    }

    func testWhatWasMeasuredIsNeverWrittenDown() {
        dusk().saw("example.com", dark: false)
        XCTAssertTrue(dusk().unsure("example.com"), "a new session knows nothing")
        XCTAssertNil(store.dictionary(forKey: "dusk.sites"))
    }

    func testAChoiceAgainstTheMeasuringIsKept() {
        let dusk = dusk()
        dusk.choose(false, for: "example.com", native: false)
        XCTAssertEqual(store.dictionary(forKey: "dusk.sites") as? [String: Bool], ["example.com": false])
        XCTAssertFalse(dusk.wanted("example.com"))
        XCTAssertFalse(dusk.unsure("example.com"), "switched by hand: not looked at")
        XCTAssertNil(dusk.script(for: "example.com", light: true), "left alone, even when seen light")

        dusk.choose(true, for: "en.wikipedia.org", native: true)
        XCTAssertTrue(dusk.wanted("en.wikipedia.org"))
        XCTAssertEqual(Dusk(store: store).sites, ["example.com": false, "en.wikipedia.org": true])
    }

    func testAChoiceThatAgreesWithTheMeasuringGoes() {
        let dusk = dusk()
        dusk.choose(false, for: "example.com", native: false)
        dusk.choose(true, for: "example.com", native: false)
        XCTAssertEqual(dusk.sites, [:])
        dusk.choose(false, for: "en.wikipedia.org", native: true)
        XCTAssertEqual(dusk.sites, [:])
        // Not measured yet is taken for light, which is what gets darkened.
        dusk.choose(true, for: "news.ycombinator.com", native: nil)
        XCTAssertEqual(dusk.sites, [:])
        dusk.choose(false, for: "news.ycombinator.com", native: nil)
        XCTAssertEqual(dusk.sites, ["news.ycombinator.com": false])
    }

    func testEveryChangeIsPassedOn() {
        let dusk = Dusk(store: store)
        let start = dusk.revision
        dusk.on = true
        dusk.on = true
        XCTAssertEqual(dusk.revision, start + 1, "only a change")
        dusk.choose(true, for: "example.com", native: true)
        XCTAssertEqual(dusk.revision, start + 2)
    }

    func testThePageIsToldOnlyAboutItsOwnSite() throws {
        let dusk = dusk()
        dusk.saw("example.com", dark: false)
        dusk.choose(false, for: "other.example", native: false)
        let script = try XCTUnwrap(dusk.script(for: "example.com"))
        XCTAssertTrue(script.contains("\"host\":\"example.com\""))
        XCTAssertTrue(script.contains("\"known\":false"))
        XCTAssertFalse(script.contains("other.example"))
        XCTAssertFalse(script.contains("/*COLOURS*/"), "the colour engine is in its place")
        XCTAssertFalse(script.contains("office"), "the Mac's names are Lun's here")
    }

    func testThePrivateSwitchIsForThisPageAlone() {
        let dusk = dusk()
        XCTAssertTrue(dusk.forced(for: "example.com", true).contains("\"choice\":true"))
        XCTAssertEqual(dusk.forced(for: "example.com", false), "window.__lunDusk && window.__lunDusk.force(false)")
        XCTAssertEqual(dusk.sites, [:])
    }

    func testTheFilterIsKeptOffGooglesEditors() {
        XCTAssertFalse(Dusk.filters("docs.google.com"))
        XCTAssertTrue(Dusk.filters("example.com"))
    }

    // MARK: - a picture of the page

    private func pixels(_ list: [(UInt8, UInt8, UInt8, UInt8)]) -> [UInt8] {
        list.flatMap { [$0.0, $0.1, $0.2, $0.3] }
    }

    func testAWhitePageIsLightAndABlackOneDark() {
        XCTAssertEqual(Dusk.dark(pixels(Array(repeating: (255, 255, 255, 255), count: 16))), false)
        XCTAssertEqual(Dusk.dark(pixels(Array(repeating: (0, 0, 0, 255), count: 16))), true)
        XCTAssertEqual(Dusk.dark(pixels(Array(repeating: (24, 24, 27, 255), count: 16))), true, "a dark grey")
    }

    func testMostOfThePageDecides() {
        let mostlyWhite = Array(repeating: (UInt8(255), UInt8(255), UInt8(255), UInt8(255)), count: 10)
            + Array(repeating: (UInt8(0), UInt8(0), UInt8(0), UInt8(255)), count: 6)
        XCTAssertEqual(Dusk.dark(pixels(mostlyWhite)), false)
        let mostlyBlack = Array(repeating: (UInt8(255), UInt8(255), UInt8(255), UInt8(255)), count: 6)
            + Array(repeating: (UInt8(0), UInt8(0), UInt8(0), UInt8(255)), count: 10)
        XCTAssertEqual(Dusk.dark(pixels(mostlyBlack)), true)
    }

    func testAMidGreyIsDarkByItsLuminanceNotItsNumber() {
        // #999 is 153 of 255, but only about 0.32 of white's light.
        XCTAssertEqual(Dusk.dark(pixels(Array(repeating: (153, 153, 153, 255), count: 4))), true)
        XCTAssertEqual(Dusk.dark(pixels(Array(repeating: (170, 170, 170, 255), count: 4))), false)
    }

    func testAPageNotDrawnYetHasNoAnswer() {
        XCTAssertNil(Dusk.dark(pixels(Array(repeating: (0, 0, 0, 0), count: 16))), "see-through, not black")
        let partly = Array(repeating: (UInt8(0), UInt8(0), UInt8(0), UInt8(0)), count: 10)
            + Array(repeating: (UInt8(255), UInt8(255), UInt8(255), UInt8(255)), count: 6)
        XCTAssertNil(Dusk.dark(pixels(partly)))
        XCTAssertNil(Dusk.dark([]))
    }

    func testOnlyWhatIsThereCounts() {
        // Half see-through, half white: white, not dark for the nothing.
        let half = Array(repeating: (UInt8(0), UInt8(0), UInt8(0), UInt8(0)), count: 8)
            + Array(repeating: (UInt8(255), UInt8(255), UInt8(255), UInt8(255)), count: 8)
        XCTAssertEqual(Dusk.dark(pixels(half)), false)
        // Premultiplied: white at half alpha is 128s, and still white.
        XCTAssertEqual(Dusk.dark(pixels(Array(repeating: (200, 200, 200, 200), count: 4))), false)
    }
}
