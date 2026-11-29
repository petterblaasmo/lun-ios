import Foundation

/// Sync with iCloud, on from the start as Search for iPhone had it, so
/// people find their Mac's tabs here without looking for a switch: on
/// unless turned off in Settings.
enum SyncDefault {
    /// For now (29 Nov 2026), as on the Mac (SyncDefault.asksFirst there):
    /// Sync with iCloud starts only where somebody turned its switch on, in
    /// Settings. A new install has it off, a "sync" line left on by a build
    /// from before is not taken up, nor is one given as a launch argument
    /// (`on`), and the welcome says where the switch is (Welcome.swift).
    /// Lun's iCloud holds a Mac's real pins, spaces and bookmarks, and no
    /// two devices have been tried against it, so no iPhone joins it that
    /// nobody asked to. Back to false, and all of it is as described above.
    static var asksFirst = true

    static let onKey = "sync"
    /// Set when the switch is turned on and gone when it is off
    /// (Prefs.turnSync), by nothing else: what `on` goes by while asksFirst.
    static let askedKey = "sync.asked"

    /// Whether sync is on as a launch finds it. `saved` is what the app
    /// itself wrote down (UserDefaults' persistent domain), not the
    /// defaults as they read: those take `-sync YES` on the command line
    /// for a line of their own.
    static func on(saved: [String: Any]) -> Bool {
        let on = saved[onKey] as? Bool
        if asksFirst { return on == true && saved[askedKey] as? Bool == true }
        return on ?? true
    }

    /// The same, for this iPhone as it stands.
    static func on(_ store: UserDefaults, domain: String? = Bundle.main.bundleIdentifier) -> Bool {
        on(saved: domain.flatMap(store.persistentDomain(forName:)) ?? [:])
    }

    /// The switch, written down: on with the line that says somebody
    /// turned it on here, off without it.
    static func write(_ on: Bool, to store: UserDefaults) {
        store.set(on, forKey: onKey)
        if on {
            store.set(true, forKey: askedKey)
        } else {
            store.removeObject(forKey: askedKey)
        }
    }
}
