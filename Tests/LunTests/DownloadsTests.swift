import Network
import XCTest
@testable import Lun

/// What comes down, what is listed, and one that broke off.
@MainActor
final class DownloadsTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: folder) }

    private func arrived(_ name: String, _ words: String) throws -> URL {
        let place = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        let file = place.appending(path: name)
        try Data(words.utf8).write(to: file)
        return file
    }

    func testAFileNeverTakesAnothersPlace() throws {
        let names = try ["a", "bb", "ccc"].map { try Downloads.keep(arrived("bill.pdf", $0), in: folder).lastPathComponent }
        XCTAssertEqual(names, ["bill.pdf", "bill 2.pdf", "bill 3.pdf"])
        XCTAssertEqual(Set(Downloads.files(in: folder).map(\.size)), [1, 2, 3])
    }

    func testOnlyFilesAreListed() throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "a folder"), withIntermediateDirectories: true)
        XCTAssertTrue(Downloads.files(in: folder).isEmpty)
        XCTAssertTrue(Downloads.files(in: folder.appending(path: "not there")).isEmpty)
    }

    /// The site hangs up half way the first time. Nothing half is listed,
    /// and trying again brings the whole file.
    func testOneThatBrokeOffIsTriedAgain() async throws {
        let site = try await Halting()
        defer { site.stop() }
        let id = UUID()
        let browser = Browser(profile: id)
        defer { browser.retire(); Profiles.erase(id) }
        let downloads = Downloads.shared
        let before = Set(Downloads.files().map(\.url))
        let address = try XCTUnwrap(URL(string: "http://127.0.0.1:\(site.port)/file.bin"))
        try XCTUnwrap(browser.active).web.startDownload(using: URLRequest(url: address)) { downloads.take($0, from: browser) }

        try await until { !downloads.failed.isEmpty }
        XCTAssertEqual(Set(Downloads.files().map(\.url)), before)

        downloads.retry(try XCTUnwrap(downloads.failed.first))
        try await until { Set(Downloads.files().map(\.url)) != before }
        let came = Set(Downloads.files().map(\.url)).subtracting(before)
        defer { for file in came { try? FileManager.default.removeItem(at: file) } }
        XCTAssertEqual(try came.map { try Data(contentsOf: $0) }, [Halting.whole])
        XCTAssertTrue(downloads.failed.isEmpty)
        downloads.dismiss()
    }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<100 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("not within ten seconds")
    }
}

/// A site of one file that hangs up half way through the first request.
private final class Halting: @unchecked Sendable {
    static let whole = Data((0..<200_000).map { UInt8($0 % 251) })
    private let listener: NWListener
    private let queue = DispatchQueue(label: "halting")
    private var asked = 0
    var port: UInt16 { listener.port?.rawValue ?? 0 }

    init() async throws {
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] in self?.answer($0) }
        await withCheckedContinuation { (ready: CheckedContinuation<Void, Never>) in
            listener.stateUpdateHandler = { [listener] state in
                guard case .ready = state else { return }
                listener.stateUpdateHandler = nil
                ready.resume()
            }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func answer(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, _, _ in
            guard data != nil else { return }
            asked += 1
            let head = "HTTP/1.1 200 OK\r\nContent-Type: application/octet-stream\r\nContent-Disposition: attachment; filename=\"half.bin\"\r\nContent-Length: \(Self.whole.count)\r\nConnection: close\r\n\r\n"
            let body = asked == 1 ? Self.whole.prefix(Self.whole.count / 2) : Self.whole
            connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in
                self.queue.asyncAfter(deadline: .now() + 0.3) { connection.cancel() }
            })
        }
    }
}
