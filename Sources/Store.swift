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

    /// Every file is written here, one after the other. On a queue that runs
    /// several at once, an older list of tabs could land on top of a newer
    /// one: tabs just closed came back, and new ones were gone.
    private static let writing = DispatchQueue(label: "store.write", qos: .utility)

    /// Puts `value` in `file`. `now`: before this returns, after whatever
    /// was still waiting to be written.
    static func put<T: Encodable & Sendable>(_ value: T, in file: URL, now: Bool = false) {
        let work: @Sendable () -> Void = {
            guard let data = try? JSONEncoder().encode(value) else { return }
            try? data.write(to: file, options: .atomic)
        }
        if now { writing.sync(execute: work) } else { writing.async(execute: work) }
    }

    /// Everything still waiting, written before this returns: Lun is being
    /// put away, and iOS may end it without a word.
    static func settle() { writing.sync {} }
}
