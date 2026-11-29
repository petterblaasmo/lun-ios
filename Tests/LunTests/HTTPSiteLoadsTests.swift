import XCTest
@testable import Lun

// An address typed without a scheme goes out over https://. Where the site
// has none, it is tried once over http://; where it has one with something
// wrong in it, or the person wrote https:// themselves, it is not.
final class HTTPSiteLoadsTests: XCTestCase {
    private func url(_ text: String) throws -> URL { try XCTUnwrap(URL(string: text)) }

    private func failure(_ code: Int, at address: String?, domain: String = NSURLErrorDomain) throws -> NSError {
        var info: [String: Any] = [:]
        if let address { info[NSURLErrorFailingURLErrorKey] = try url(address) }
        return NSError(domain: domain, code: code, userInfo: info)
    }

    func testOnlyAnAddressTypedWithoutASchemeIsAGuess() {
        XCTAssertEqual(Address.guessed(from: "example.com")?.absoluteString, "https://example.com")
        XCTAssertEqual(Address.guessed(from: " example.com/a?b=c ")?.absoluteString, "https://example.com/a?b=c")
        XCTAssertNil(Address.guessed(from: "https://example.com"), "written with https://, it is taken at its word")
        XCTAssertNil(Address.guessed(from: "HTTPS://example.com"))
        XCTAssertNil(Address.guessed(from: "http://example.com"))
        XCTAssertNil(Address.guessed(from: "localhost:3000"), "already http")
        XCTAssertNil(Address.guessed(from: "192.168.1.1"))
        XCTAssertNil(Address.guessed(from: "swift concurrency"), "a search")
        XCTAssertNil(Address.guessed(from: ""))
    }

    func testASiteWithNoHTTPSIsTriedOverHTTP() throws {
        let guessed = try url("https://example.com/a?b=c")
        for code in [NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorSecureConnectionFailed] {
            let plain = Address.withoutHTTPS(guessed, after: try failure(code, at: "https://example.com/a?b=c"))
            XCTAssertEqual(plain?.absoluteString, "http://example.com/a?b=c", "code \(code)")
        }
        // WebKit names the address with the slash it added.
        let home = Address.withoutHTTPS(try url("https://example.com"), after: try failure(NSURLErrorCannotConnectToHost, at: "https://example.com/"))
        XCTAssertEqual(home?.absoluteString, "http://example.com")
        let port = Address.withoutHTTPS(try url("https://example.com:8443/x"), after: try failure(NSURLErrorTimedOut, at: "https://example.com:8443/x"))
        XCTAssertEqual(port?.absoluteString, "http://example.com:8443/x")
    }

    func testACertificateThatCannotBeTrustedIsNotPaperedOver() throws {
        let guessed = try url("https://example.com")
        for code in [
            NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
            NSURLErrorServerCertificateNotYetValid, NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired,
        ] {
            XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(code, at: "https://example.com/")), "code \(code)")
        }
    }

    func testOtherFailuresStayFailures() throws {
        let guessed = try url("https://example.com")
        for code in [
            NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorNotConnectedToInternet,
            NSURLErrorNetworkConnectionLost, NSURLErrorCancelled, NSURLErrorBadServerResponse,
        ] {
            XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(code, at: "https://example.com/")), "code \(code)")
        }
        // The same number from somebody else's list of errors means something else.
        XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(NSURLErrorTimedOut, at: "https://example.com/", domain: "WebKitErrorDomain")))
        XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(NSURLErrorTimedOut, at: nil)), "no saying what failed")
    }

    func testASiteThatAnsweredAndSentYouElsewhereHasHTTPS() throws {
        let guessed = try url("https://example.com")
        XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(NSURLErrorTimedOut, at: "https://other.example/")))
        XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(NSURLErrorTimedOut, at: "https://example.com:8443/")))
        XCTAssertNil(Address.withoutHTTPS(guessed, after: try failure(NSURLErrorTimedOut, at: "http://example.com/")), "http was tried already")
    }

    func testOnlyAnHTTPSAddressIsTakenBack() throws {
        XCTAssertNil(Address.withoutHTTPS(try url("http://example.com"), after: try failure(NSURLErrorTimedOut, at: "http://example.com/")))
    }
}
