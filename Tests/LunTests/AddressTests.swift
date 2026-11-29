import XCTest
@testable import Lun

final class AddressTests: XCTestCase {
    func testAnAddressWithoutASchemeGetsHTTPS() {
        XCTAssertEqual(Address.url(from: "example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(Address.url(from: "  example.com/a?b=c  ")?.absoluteString, "https://example.com/a?b=c")
    }

    func testAnAddressWithASchemeIsKeptAsTyped() {
        XCTAssertEqual(Address.url(from: "http://example.com/a")?.absoluteString, "http://example.com/a")
        XCTAssertEqual(Address.url(from: "HTTPS://example.com")?.absoluteString, "HTTPS://example.com")
    }

    func testWordsAreNotAnAddress() {
        XCTAssertNil(Address.url(from: ""))
        XCTAssertNil(Address.url(from: "swift"))
        XCTAssertNil(Address.url(from: "swift concurrency"))
        XCTAssertNil(Address.url(from: "what is example.com"))
        XCTAssertNil(Address.url(from: "3.14"), "an ending has to be letters")
    }

    func testThisMachineAndTheHomeNetworkGetHTTP() {
        XCTAssertEqual(Address.url(from: "localhost:3000")?.absoluteString, "http://localhost:3000")
        XCTAssertEqual(Address.url(from: "192.168.1.1")?.absoluteString, "http://192.168.1.1")
        XCTAssertEqual(Address.url(from: "10.0.0.2/admin")?.absoluteString, "http://10.0.0.2/admin")
        XCTAssertEqual(Address.url(from: "1.1.1.1")?.absoluteString, "https://1.1.1.1")
    }

    func testASchemeThatIsNotOursIsNotAnAddress() {
        XCTAssertNil(Address.url(from: "ftp://example.com"))
        XCTAssertNil(Address.url(from: "myapp://open"))
    }

    func testAMailAddressIsNotAPlace() {
        XCTAssertNil(Address.url(from: "someone@example.com"))
    }

    func testPrettyDropsWWWAndALoneSlash() throws {
        XCTAssertEqual(Address.pretty(try XCTUnwrap(URL(string: "https://www.example.com/"))), "example.com")
        XCTAssertEqual(Address.pretty(try XCTUnwrap(URL(string: "https://example.com"))), "example.com")
        XCTAssertEqual(Address.pretty(try XCTUnwrap(URL(string: "https://www.example.com/a/b"))), "example.com/a/b")
    }

    func testHostIsJustTheSite() throws {
        XCTAssertEqual(Address.host(try XCTUnwrap(URL(string: "https://www.example.com/a/b?c=d"))), "example.com")
        XCTAssertEqual(Address.host(try XCTUnwrap(URL(string: "about:blank"))), "about:blank")
    }
}
