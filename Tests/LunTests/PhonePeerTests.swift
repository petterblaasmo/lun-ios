import XCTest
@testable import Lun

/// This iPhone at one end of a stand-in iCloud and a real Mac at the other:
/// Tests/sync_with_mac.py runs both and says what each is to do. Skipped
/// but for it. The iPhone's part is Sync itself, over a folder; only the
/// list of bookmarks is played.
@MainActor
final class PhonePeerTests: XCTestCase {
    private struct Order: Decodable {
        var `do`: String
        /// The folder standing for iCloud.
        var cloud: String?
        var marks: [Bookmark]?
    }

    private struct Answer: Encodable {
        var marks: [Bookmark]
        var sent: [String]
    }

    func testDoesWhatItIsTold() async throws {
        guard let path = ProcessInfo.processInfo.environment["LUN_PEER"] else {
            throw XCTSkip("run by Tests/sync_with_mac.py")
        }
        let desk = URL(fileURLWithPath: path, isDirectory: true)
        // The Mac's spaces come too, and may choose one here.
        let space = Prefs.shared.syncSpace
        defer { Prefs.shared.syncSpace = space }

        let phone = StandInPhone()
        var sync: Sync?, engine: FolderEngine?
        var idle = 0
        for n in 0... {
            let order = desk.appendingPathComponent("order-\(n).json")
            while !FileManager.default.fileExists(atPath: order.path) {
                try await Task.sleep(for: .milliseconds(20))
                idle += 1
                guard idle < 15_000 else { return XCTFail("nobody has said anything for five minutes") }
            }
            idle = 0
            let now = try JSONDecoder().decode(Order.self, from: Data(contentsOf: order))
            var sent: [String] = []
            switch now.do {
            case "launch":
                // With what the last run kept, when there was one, and this
                // list, whatever that run left.
                phone.marks = now.marks ?? phone.marks
                // The same one again: CKSyncEngine keeps its place too, and
                // hands over only what is new since.
                let folder = try engine ?? FolderEngine(folder: URL(fileURLWithPath: XCTUnwrap(now.cloud), isDirectory: true))
                let made = Sync(local: phone, file: desk.appendingPathComponent("sync.json"), allowed: { true }) { owner, _ in
                    folder.owner = owner
                    return folder
                }
                (sync, engine) = (made, folder)
                made.start()
                await made.join()
            case "end":
                sync?.flush()
                sync = nil
            case "forget":
                (sync, engine) = (nil, nil)
                Store.settle()
                try? FileManager.default.removeItem(at: desk.appendingPathComponent("sync.json"))
                phone.marks = []
            case "bookmarks":
                phone.marks = try XCTUnwrap(now.marks)
                sync?.putBookmarks(phone.marks)
            case "sync":
                sync?.publish(nil)
                sent = engine?.flush() ?? []
            case "fetch":
                try await engine?.fetch()
            case "quit":
                return
            default:
                break
            }
            let answer = try JSONEncoder().encode(Answer(marks: phone.marks, sent: sent))
            try answer.write(to: desk.appendingPathComponent("answer-\(n).json"), options: .atomic)
        }
    }
}
