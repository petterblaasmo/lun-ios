import SwiftUI
import WebKit

// Profiles: whole separate browsers in one app, as on the Mac. A profile
// holds its own tabs, its own cookies, sign-ins and site storage, its own
// history and its own searches. One is in front at a time; switching
// writes down the one leaving and brings the other back where it was.
//
// There is always one, "Personal": everything there was before profiles,
// left where it was — the same store and the same files — so nobody's data
// moves. Until a second one is made in Settings › Profiles, nothing about
// profiles shows anywhere, and no file is written for them.
//
// Shared by every profile, on purpose: the settings (engine, look, Shield
// and its lists, dark pages), Your Info, the sites' own settings and what
// was hidden on them. Pins and bookmarks are Personal's, and only Personal
// syncs, as on the Mac. Private tabs belong to no profile: they keep the
// one store in memory they always had.

struct Profile: Codable, Identifiable, Equatable, Hashable {
    var id: UUID
    var name: String

    /// The Mac's own id for Personal, so the two say the same thing.
    static let personalID = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1") ?? UUID()
    static let personalName = "Personal"
    static let personal = Profile(id: personalID, name: personalName)

    var isPersonal: Bool { id == Profile.personalID }

    /// Its name as shown: Personal's in the iPhone's language until it's
    /// renamed.
    var title: String {
        isPersonal && name == Profile.personalName ? String(localized: "Personal") : name
    }

    /// One letter for where there is room for no more.
    var initial: String { title.first.map { String($0).uppercased() } ?? "" }
}

@MainActor
final class Profiles: ObservableObject {
    static let shared = Profiles()

    /// Every profile, Personal first, the rest in the order they were made.
    @Published private(set) var list: [Profile]
    /// The one in front.
    @Published private(set) var currentID: UUID

    private let file: URL
    private let defaults: UserDefaults
    private static let currentKey = "profile.current"

    init(file: URL = Store.file("profiles.json"), defaults: UserDefaults = Store.settings) {
        self.file = file
        self.defaults = defaults
        let list = Profiles.read(from: file)
        self.list = list
        let saved = defaults.string(forKey: Profiles.currentKey).flatMap(UUID.init)
        currentID = saved.flatMap { id in list.first { $0.id == id }?.id } ?? Profile.personalID
    }

    /// More than one: only then does anything about profiles show.
    var several: Bool { list.count > 1 }

    var current: Profile { profile(currentID) }

    func profile(_ id: UUID) -> Profile { list.first { $0.id == id } ?? .personal }

    // MARK: - the file

    /// The profiles as kept: no file, or one that doesn't read, is Personal
    /// alone. Personal is always there, and always first.
    nonisolated static func read(from file: URL) -> [Profile] {
        let saved = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([Profile].self, from: $0) } ?? []
        let personal = saved.first(where: \.isPersonal) ?? .personal
        var seen: Set<UUID> = [Profile.personalID]
        let others = saved.filter { !$0.isPersonal && seen.insert($0.id).inserted }
        return [personal] + others
    }

    private func write() {
        // Personal alone, named as it always was, is no file at all.
        if list == [.personal] {
            try? FileManager.default.removeItem(at: file)
            return
        }
        guard let data = try? JSONEncoder().encode(list) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    // MARK: - making, renaming, choosing

    /// A new profile, signed out of everything, with no history.
    @discardableResult
    func add(named name: String) -> Profile? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let made = Profile(id: UUID(), name: name)
        list.append(made)
        write()
        return made
    }

    func rename(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let at = list.firstIndex(where: { $0.id == id }) else { return }
        list[at].name = name
        write()
    }

    /// The one in front from now on, at the next launch too.
    func choose(_ id: UUID) {
        guard list.contains(where: { $0.id == id }) else { return }
        currentID = id
        if id == Profile.personalID {
            defaults.removeObject(forKey: Profiles.currentKey)
        } else {
            defaults.set(id.uuidString, forKey: Profiles.currentKey)
        }
    }

    /// A profile and all it holds, gone from this iPhone: its tabs and
    /// their pictures, its closed pages, its history and searches, and its
    /// cookies and sign-ins. Never Personal, and never the one in front:
    /// Personal comes to the front first (ProfilesPage).
    func delete(_ id: UUID) {
        guard id != Profile.personalID, id != currentID, list.contains(where: { $0.id == id }) else { return }
        list.removeAll { $0.id == id }
        write()
        Profiles.erase(id)
    }

    /// Its files and pictures now, its store as soon as WebKit lets it go.
    /// A store still in use stays until the next launch's `tidy`.
    nonisolated static func erase(_ id: UUID) {
        for key in Session.keys(in: [session(id)]) { Snapshots.remove(key) }
        for file in [session(id), closed(id), history(id), searches(id)] {
            try? FileManager.default.removeItem(at: file)
        }
        Task { @MainActor in
            stores.removeValue(forKey: id)
            try? await WKWebsiteDataStore.remove(forIdentifier: id)
        }
    }

    /// At launch: the stores of profiles no longer here (deleted while a
    /// page still held the store, or by a build that crashed meanwhile).
    func tidy() {
        let kept = Set(list.map(\.id))
        WKWebsiteDataStore.fetchAllDataStoreIdentifiers { ids in
            for id in ids where !kept.contains(id) {
                Task { @MainActor in try? await WKWebsiteDataStore.remove(forIdentifier: id) }
            }
        }
    }

    // MARK: - what each holds

    /// Personal's files are the ones there always were; another's carry its
    /// id: session.json and session-<id>.json.
    nonisolated static func fileName(_ base: String, for id: UUID) -> String {
        id == Profile.personalID ? "\(base).json" : "\(base)-\(id.uuidString).json"
    }

    nonisolated static func session(_ id: UUID) -> URL { Store.file(fileName("session", for: id)) }
    nonisolated static func closed(_ id: UUID) -> URL { Store.file(fileName("closed", for: id)) }
    nonisolated static func history(_ id: UUID) -> URL { Store.file(fileName("history", for: id)) }
    nonisolated static func searches(_ id: UUID) -> URL { Store.file(fileName("searches", for: id)) }

    /// Each profile's own store, made once: WebKit shares a process between
    /// views that ask for the same store object.
    private static var stores: [UUID: WKWebsiteDataStore] = [:]

    /// Its cookies and sign-ins. Personal's is the store there always was;
    /// another's is WebKit's store under the profile's own id.
    static func store(_ id: UUID) -> WKWebsiteDataStore {
        if id == Profile.personalID { return .default() }
        if let made = stores[id] { return made }
        let made = WKWebsiteDataStore(forIdentifier: id)
        stores[id] = made
        return made
    }
}

/// The browser in front: the profile chosen's, made again whenever another
/// is chosen. One live profile at a time: the one leaving writes itself
/// down first, then the other comes back from its files where it was.
@MainActor
final class Front: ObservableObject {
    static let shared = Front()

    @Published private(set) var browser: Browser

    private init() {
        assert(Shortcuts.up, "a page made before the app is up ends it when tapped")
        browser = Browser(profile: Profiles.shared.currentID)
        Profiles.shared.tidy()
    }

    func show(profile id: UUID) {
        guard id != browser.profileID, Profiles.shared.list.contains(where: { $0.id == id }) else { return }
        browser.retire()
        Profiles.shared.choose(id)
        browser = Browser(profile: id)
    }
}

/// Every profile to switch to, for a menu or a dialog: the one in front
/// marked, and a tap on another brings it.
struct ProfileChoices: View {
    let current: UUID
    @ObservedObject private var profiles = Profiles.shared

    var body: some View {
        ForEach(profiles.list) { profile in
            Button {
                Feel.tick()
                Front.shared.show(profile: profile.id)
            } label: {
                if profile.id == current {
                    Label(profile.title, systemImage: "checkmark")
                } else {
                    Text(profile.title)
                }
            }
        }
    }
}

/// Settings › Profiles: make one, rename one, and see which is in front.
struct ProfilesPage: View {
    let current: UUID
    @ObservedObject private var profiles = Profiles.shared
    @State private var naming = false
    @State private var renaming: Profile?
    @State private var deleting: Profile?
    @State private var name = ""

    var body: some View {
        Form {
            Section {
                ForEach(profiles.list) { profile in
                    Button {
                        name = profile.title
                        renaming = profile
                    } label: {
                        LabeledContent {
                            if profile.id == current { Text("In use") }
                        } label: {
                            Text(profile.title).foregroundStyle(Palette.ink)
                        }
                    }
                    .swipeActions {
                        // Personal holds what there was before profiles: it stays.
                        if !profile.isPersonal {
                            Button("Delete", role: .destructive) { deleting = profile }
                        }
                    }
                }
                Button("New Profile…") {
                    name = ""
                    naming = true
                }
            } footer: {
                Text("Each profile has its own tabs, sign-ins, cookies, history and searches. Settings, ad blocking, Your Info and bookmarks are shared. Pins are kept in Personal, and only Personal syncs with iCloud.")
            }
        }
        .navigationTitle("Profiles")
        .navigationBarTitleDisplayMode(.inline)
        .alert("New Profile", isPresented: $naming) {
            TextField("Work", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Create") { profiles.add(named: name) }
        } message: {
            Text("Signed out of every site, with no history of its own yet.")
        }
        .confirmationDialog(
            deleting.map { String(localized: "Delete “\($0.title)”?") } ?? "",
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Profile", role: .destructive) {
                guard let profile = deleting else { return }
                if Front.shared.browser.profileID == profile.id { Front.shared.show(profile: Profile.personalID) }
                profiles.delete(profile.id)
            }
        } message: {
            Text(Device.pad
                 ? "Its tabs, cookies, sign-ins, history and searches are erased from this iPad."
                 : "Its tabs, cookies, sign-ins, history and searches are erased from this iPhone." as LocalizedStringKey)
        }
        .alert("Rename Profile", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                // Personal's name as shown isn't a new one: it stays the iPhone's.
                if let profile = renaming, name != profile.title { profiles.rename(profile.id, to: name) }
            }
        }
    }
}
