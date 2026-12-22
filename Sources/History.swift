import Foundation

// Where you have been, ranked by how often and how lately — the same rule as
// the Mac, because it is the rule that makes three letters enough.

struct Suggestion: Identifiable, Equatable {
    let key: String
    let title: String
    let url: URL
    /// A tab already open on it: taking it goes there.
    var tab: UUID? = nil
    /// Words the search engine proposed, not a place from history.
    var search = false
    /// Words searched before, from history, rather than proposed now.
    var recent = false
    var id: String { (tab != nil ? "tab:" : search ? "search:" : "") + key }
}

private struct Visit: Codable {
    var url: String
    var key: String
    var title: String
    var count: Int
    var last: Date
}

/// Words searched for, kept apart from the places: every results page is
/// one place to `Address.pretty` (google.com/search), so the words were
/// lost and the same search had to be typed out whole again.
struct Searched: Codable, Equatable {
    var words: String
    var count: Int
    var last: Date
}

@MainActor
final class History: ObservableObject {
    private var visits: [String: Visit] = [:]
    private var searched: [String: Searched] = [:]
    private var saving = false

    /// Where the places and the searches are kept: a profile's own files
    /// (Profiles.history, Profiles.searches), Personal's by default.
    private let file: URL
    private let searchesFile: URL

    init(profile: UUID = Profile.personalID) {
        file = Profiles.history(profile)
        searchesFile = Profiles.searches(profile)
        load()
    }

    /// A results page came in: its words are a search to offer again.
    func record(search words: String) {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = words.lowercased()
        guard !key.isEmpty else { return }
        var seen = searched[key] ?? Searched(words: words, count: 0, last: Date())
        seen.words = words
        seen.count += 1
        seen.last = Date()
        searched[key] = seen
        save()
    }

    /// Searches made before that what is typed starts, or starts a word of.
    func searches(for typed: String, limit: Int = 3) -> [String] {
        History.searches(Array(searched.values), for: typed, limit: limit, now: Date())
    }

    static func searches(_ list: [Searched], for typed: String, limit: Int, now: Date) -> [String] {
        let needle = typed.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return [] }
        return list
            .compactMap { search -> (String, Double)? in
                let lower = search.words.lowercased()
                let rank: Double
                if lower.hasPrefix(needle) {
                    rank = 6
                } else if needle.count >= 2, lower.contains(" " + needle) {
                    rank = 2
                } else {
                    return nil
                }
                let days = max(0, now.timeIntervalSince(search.last) / 86_400)
                return (search.words, rank + Double(search.count) * exp(-days / 30))
            }
            .sorted { $0.1 == $1.1 ? $0.0.count < $1.0.count : $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    func record(_ url: URL, title: String) {
        guard url.scheme?.hasPrefix("http") == true else { return }
        let key = Address.pretty(url).lowercased()
        guard !key.isEmpty else { return }

        // Reading a deep page is also a visit to the site: nobody types a
        // domain meaning to land halfway down it.
        if let host = url.host(), key.contains("/") {
            let root = (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host).lowercased()
            var home = visits[root] ?? Visit(
                url: "https://" + root + "/", key: root, title: "", count: 0, last: Date()
            )
            home.count += 1
            home.last = Date()
            visits[root] = home
        }

        if var seen = visits[key] {
            seen.count += 1
            seen.last = Date()
            if !title.isEmpty { seen.title = title }
            visits[key] = seen
        } else {
            visits[key] = Visit(
                url: url.absoluteString, key: key, title: title, count: 1, last: Date()
            )
        }
        save()
    }

    /// An address typed that the site answered from another one, twitter.com
    /// from x.com, is a place too, as Chrome keeps it: otherwise only the
    /// site it went to was ever here, and "tw" never became twitter.com
    /// again. Only soon after it was typed, while the page that came in is
    /// still the one it asked for.
    static func keeps(typed: URL, for landed: URL, after seconds: TimeInterval) -> Bool {
        guard typed.scheme?.hasPrefix("http") == true, seconds < 30 else { return false }
        return Address.host(typed).lowercased() != Address.host(landed).lowercased()
    }

    /// Whether you have been to the site, any page of it: an address typed
    /// to it that can't be found is worth another go (DNSRetry).
    func visited(site host: String) -> Bool {
        let host = host.lowercased()
        return visits[host.hasPrefix("www.") ? String(host.dropFirst(4)) : host] != nil
    }

    func suggestions(for typed: String, limit: Int = 3) -> [Suggestion] {
        let needle = strip(typed)
        // An empty field proposes nothing.
        guard !needle.isEmpty else { return [] }

        let now = Date()
        return visits.values
            .compactMap { visit -> (Suggestion, Double)? in
                guard let rank = rank(visit.key, against: needle),
                      let url = URL(string: visit.url)
                else { return nil }
                let front = visit.key.contains("/") ? 0.0 : 1.5
                return (
                    Suggestion(key: visit.key, title: visit.title, url: url),
                    rank + frecency(visit, now: now) + front
                )
            }
            .sorted { $0.1 == $1.1 ? $0.0.key.count < $1.0.key.count : $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    /// The rest of the place `typed` starts, in grey after the caret. From
    /// one letter, as on the Mac: only the top place, and only a whole
    /// site, so "b" opens the site visited most that starts with it and
    /// never a page deep inside one. From two, the first place that starts
    /// with it.
    func completion(for typed: String, among options: [Suggestion]) -> String? {
        let lower = typed.lowercased()
        guard !lower.isEmpty else { return nil }
        let single = lower.count == 1
        guard let hit = options.prefix(single ? 1 : options.count).first(where: { $0.key.hasPrefix(lower) })
        else { return nil }
        let rest = String(hit.key.dropFirst(lower.count))
        if single, hit.key.contains("/") || Address.url(from: typed + rest) == nil { return nil }
        return rest.isEmpty ? nil : rest
    }

    /// The sites visited most, lately: whole sites, not pages.
    func top(_ limit: Int) -> [Suggestion] {
        let now = Date()
        return visits.values
            .filter { !$0.key.contains("/") }
            .sorted { frecency($0, now: now) > frecency($1, now: now) }
            .prefix(limit)
            .compactMap { visit in URL(string: visit.url).map { Suggestion(key: visit.key, title: visit.title, url: $0) } }
    }

    /// A site taken out of Often visited: its visits go, pages and all, so
    /// it only comes back by being visited again, often.
    func remove(site key: String) {
        objectWillChange.send()
        visits = visits.filter { $0.key != key && !$0.key.hasPrefix(key + "/") }
        save()
    }

    /// A page as the History screen shows it.
    struct Page: Identifiable, Equatable {
        let key: String
        let title: String
        let url: URL
        let last: Date
        var id: String { key }
    }

    struct Day: Identifiable, Equatable {
        let start: Date
        var pages: [Page]
        var id: Date { start }
    }

    var isEmpty: Bool { visits.isEmpty && searched.isEmpty }

    /// The pages visited, newest first; with words, those that have every
    /// one of them in their title or address.
    func pages(matching words: String = "") -> [Page] {
        let words = words.split(whereSeparator: \.isWhitespace).map(String.init)
        // A site only here because a page inside it was read (see record)
        // has no title: it was never on screen itself.
        let inside = Set(visits.keys.compactMap { key in key.contains("/") ? Self.site(of: key) : nil })
        return visits.values
            .filter { visit in
                if visit.title.isEmpty, inside.contains(visit.key) { return false }
                return words.allSatisfy {
                    visit.title.localizedStandardContains($0) || visit.key.localizedStandardContains($0)
                }
            }
            // A page before its own site, whose moment is the page's.
            .sorted { $0.last == $1.last ? $0.key.count > $1.key.count : $0.last > $1.last }
            .compactMap { visit in
                URL(string: visit.url).map { Page(key: visit.key, title: visit.title, url: $0, last: visit.last) }
            }
    }

    /// Pages in order, a day at a time.
    static func days(_ pages: [Page], calendar: Calendar = .current) -> [Day] {
        pages.reduce(into: []) { days, page in
            let start = calendar.startOfDay(for: page.last)
            if days.last?.start == start {
                days[days.count - 1].pages.append(page)
            } else {
                days.append(Day(start: start, pages: [page]))
            }
        }
    }

    /// One page taken out. Its site goes too when only that page had put it
    /// here, or it would stay behind in the suggestions.
    func remove(page key: String) {
        objectWillChange.send()
        visits[key] = nil
        let site = Self.site(of: key)
        if visits[site]?.title.isEmpty == true, !visits.keys.contains(where: { $0.hasPrefix(site + "/") }) {
            visits[site] = nil
        }
        save()
    }

    private static func site(of key: String) -> String {
        key.split(separator: "/", maxSplits: 1).first.map(String.init) ?? key
    }

    func forget() {
        objectWillChange.send()
        visits = [:]
        searched = [:]
        save()
    }

    /// What was visited since a moment: its places go. A place visited
    /// before and again since goes too; there is no telling the visits apart.
    func forget(since moment: Date) {
        objectWillChange.send()
        visits = visits.filter { $0.value.last < moment }
        searched = searched.filter { $0.value.last < moment }
        save()
    }

    private func rank(_ key: String, against needle: String) -> Double? {
        if key.hasPrefix(needle) { return 6 }
        let host = key.split(separator: "/").first.map(String.init) ?? key
        if let dot = host.range(of: "."), host[dot.upperBound...].hasPrefix(needle) { return 3 }
        if needle.count >= 2, host.contains(needle) { return 2 }
        return nil
    }

    private func frecency(_ visit: Visit, now: Date) -> Double {
        let days = max(0, now.timeIntervalSince(visit.last) / 86_400)
        return Double(visit.count) * exp(-days / 30)
    }

    private func strip(_ typed: String) -> String {
        var text = typed.trimmingCharacters(in: .whitespaces).lowercased()
        for scheme in ["https://", "http://"] where text.hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
        }
        if text.hasPrefix("www.") { text = String(text.dropFirst(4)) }
        return text
    }

    private func load() {
        if let data = try? Data(contentsOf: file),
           let list = try? JSONDecoder().decode([Visit].self, from: data) {
            visits = Dictionary(uniqueKeysWithValues: list.map { ($0.key, $0) })
        }
        if let data = try? Data(contentsOf: searchesFile),
           let list = try? JSONDecoder().decode([Searched].self, from: data) {
            searched = Dictionary(list.map { ($0.words.lowercased(), $0) }, uniquingKeysWith: { $1 })
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, saving else { return }
            saving = false
            let (list, words) = kept()
            let file = file
            let searchesFile = searchesFile
            DispatchQueue.global(qos: .utility).async {
                History.write(list, words, file: file, searchesFile: searchesFile)
            }
        }
    }

    /// Written now, before this returns: its profile is being left, and a
    /// write still waiting would come after the other profile's read.
    func flush() {
        guard saving else { return }
        saving = false
        let (list, words) = kept()
        History.write(list, words, file: file, searchesFile: searchesFile)
    }

    /// What is written down: the thousand places and the five hundred
    /// searches that count most.
    private func kept() -> ([Visit], [Searched]) {
        let now = Date()
        let list = visits.values
            .sorted { self.frecency($0, now: now) > self.frecency($1, now: now) }
            .prefix(1_000)
            .map { $0 }
        let words = searched.values
            .sorted { $0.last > $1.last }
            .prefix(500)
            .map { $0 }
        return (list, words)
    }

    private nonisolated static func write(_ list: [Visit], _ words: [Searched], file: URL, searchesFile: URL) {
        if let data = try? JSONEncoder().encode(list) {
            try? data.write(to: file, options: .atomic)
        }
        if let data = try? JSONEncoder().encode(words) {
            try? data.write(to: searchesFile, options: .atomic)
        }
    }
}
