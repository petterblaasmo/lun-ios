import Foundation

// Where this browser keeps what it knows. Its own container, its own settings —
// nothing here reaches for anything on a Mac, and nothing on a Mac reaches for
// anything here.
enum Store {
    static let folder: URL = {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Not there on a fresh install until something makes it: a file
        // written into it before then was never written at all.
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    static func file(_ name: String) -> URL {
        folder.appendingPathComponent(name)
    }

    static let settings = UserDefaults.standard
}
