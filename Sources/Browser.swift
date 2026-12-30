import SwiftUI
import WebKit
import Combine

// Everything the app knows: which tabs exist, which one is showing, and what is
// summoned over it.

@MainActor
final class Browser: NSObject, ObservableObject {
    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var activeID: Tab.ID? {
        didSet {
            // Another tab in front: the new tab is no longer closed back to
            // the tab it was made from (see close).
            if madeFrom?.tab != activeID { madeFrom = nil }
            guard activeID != oldValue else { return }
            // Only the tab in front is told as the pill folds: one left with
            // it folded came back with its own bar under the open pill. A tab
            // starts with the pill open however it came to the front, the
            // one before it closed included.
            chrome.unfold(animated: false)
            if let active { cover(active) }
            // In front now: a try at a site that couldn't be found, waiting
            // for that, goes (DNSRetry).
            active?.dnsRetry.shown()
        }
    }
    /// The new tab in front and the tab it was made from, until another tab
    /// is looked at.
    private var madeFrom: (tab: Tab.ID, from: Tab.ID)?

    @Published var editing = false {
        didSet {
            Keyboard.fieldUp = editing
            // The keyboard leaves the moment the field is put away, not when
            // the field's own exit has finished animating: until then the
            // field would still be first responder, and the keyboard would
            // wait for it.
            if oldValue, !editing {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                NotificationCenter.default.post(name: Keyboard.release, object: nil)
            }
        }
    }
    @Published var typed = "" { didSet { guess() } }
    @Published private(set) var offers: [Suggestion] = []
    @Published private(set) var ending: String?
    /// Asked for the sheet of every tab. The sheet's own position belongs to
    /// the gesture that moves it; this only says where it should end up.
    @Published var showingTabs = false
    /// Which tabs the tabs screen shows: the private ones, or the others.
    /// Follows the page in front while the screen is away.
    @Published var privateView = false
    /// The pill held: the page's own menu.
    @Published var holding = false
    /// Tabs held on a page: its menu is up (TabsMenu).
    @Published var tabsMenu = false
    /// The system's find bar is up; the pill steps aside for it.
    @Published var finding = false
    @Published var settings = false
    /// The bookmarks, and the other devices' tabs.
    @Published var showingBookmarks = false
    /// The folder the bookmarks open on (a folder tapped on New tab).
    var bookmarkFolder: Bookmark.ID?
    @Published var showingOthers = false
    /// What the open tabs are searched for; nil while they aren't.
    @Published var tabQuery: String?
    @Published var showingHistory = false
    @Published var showingDownloads = false
    /// "This site", out of the page's menu.
    @Published var siteSheet = false
    /// Hide Elements: the page in front is being picked from (Site.swift).
    @Published var zapping: Zapping?
    /// The screen has room for the sidebar (Shell), whether or not it shows.
    @Published var roomy = false
    /// How far an iPad window's own buttons reach in from its top leading
    /// corner (WindowControls); 0 with none there.
    @Published var controls: CGFloat = 0
    /// What a private tab took off its pages: for that tab only, never
    /// written down.
    var passingVeils: [UUID: [Veil]] = [:]
    /// The hidden thing shown again, outlined, from This site's list.
    @Published var peekedVeil: String?
    /// Held the count: close every tab?
    @Published var askingCloseAll = false
    /// Which profile to switch to, asked from the tabs' menu.
    @Published var choosingProfile = false
    /// Private tabs behind Face ID until it's given.
    @Published var locked = false
    /// What the search engine proposes for the words typed, when asked to.
    @Published private(set) var searches: [Suggestion] = []
    private var asking: URLSessionDataTask?
    /// Pages closed lately, newest first, to bring back.
    @Published private(set) var closed: [Session.Entry] = []
    private var findWatch: NSObjectProtocol?
    /// The last page that asked something (alert, confirm, prompt), when
    /// it was answered, and how many it asked in a row, each the moment the
    /// one before was answered.
    private var questions: (page: ObjectIdentifier, at: Date, inARow: Int)?
    /// Bumped when what was typed can't be anywhere. The field shivers.
    @Published private(set) var refusals = 0
    /// A word over the pill, and gone: the Mac's toasts.
    @Published private(set) var toast: String?
    /// What can be done about it, on a button beside the word.
    struct Remedy {
        let title: String
        let act: () -> Void
    }
    @Published private(set) var remedy: Remedy?
    private var toastTimer: DispatchWorkItem?

    let history: History
    /// How far the pill is folded. Its own object, so that a page scrolling
    /// redraws the pill and nothing else.
    let chrome = Chrome()
    /// The screen's safe area, for telling each page how much of it the
    /// status bar and the pill cover.
    var safe = EdgeInsets() { didSet { if safe != oldValue { cover(); rail = Rail.of(safe) } } }
    /// The column beside the camera, where the Duo's screens have one.
    @Published private(set) var rail = Rail()

    private var bag = Set<AnyCancellable>()
    private var saving = false
    /// Another profile is in front now (retire): nothing more is written.
    private var retired = false
    private static var launched = false

    var active: Tab? { tabs.first { $0.id == activeID } }
    var activeIndex: Int? { tabs.firstIndex { $0.id == activeID } }
    var completed: String { typed + (ending ?? "") }
    /// An address typed into the field, by the tab it was sent to, until
    /// that tab's page has come in (see didFinish).
    private var typedTo: [UUID: (url: URL, at: Date)] = [:]
    var pinnedCount: Int { tabs.filter { $0.pin != nil }.count }

    /// The page either side of this one, as walking the pill reaches them.
    func neighbour(_ step: Int) -> Tab? {
        guard let here = activeIndex else { return nil }
        let there = here + step
        return tabs.indices.contains(there) ? tabs[there] : nil
    }

    /// The profile whose tabs these are (Profiles.swift): its cookies and
    /// sign-ins are every one of its tabs' but the private ones.
    let profileID: UUID

    init(profile: UUID = Profile.personalID) {
        profileID = profile
        history = History(profile: profile)
        super.init()
        defer {
            offering = Offering(self, prefs: .shared)
            Sync.shared.attach(self)
            if Prefs.shared.sync { Sync.shared.start() }
        }
        // Once a launch, not again with each profile chosen.
        if !Browser.launched {
            Browser.launched = true
            Shield.shared.compile()
            Lists.shared.start()
        }
        // Dark pages (see Dusk.swift), turned on or off or switched for a
        // site: every tab's next page, and the page each is showing now.
        Dusk.shared.$revision
            .dropFirst()
            .sink { [weak self] _ in
                // Published before it is set; the pages read the set one.
                DispatchQueue.main.async { self?.redusk() }
            }
            .store(in: &bag)
        // And Lun going dark or light. A moment later: a page that has a
        // dark look of its own is drawn in it first, and is seen to be dark.
        Dusk.shared.$dark
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self] _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self?.redusk() }
            }
            .store(in: &bag)
        chrome.moved = { [weak self] in
            guard let self, let tab = self.active else { return }
            self.cover(tab)
        }
        Favicons.shared.arrived = { [weak self] key, image in
            for tab in self?.tabs ?? [] where tab.address.flatMap(Favicons.key) == key {
                tab.icon = image
            }
        }
        // Whichever tab comes to the front loads, if it hasn't yet: one
        // brought back from yesterday, or a pin from another device.
        $activeID
            .removeDuplicates()
            .sink { [weak self] id in
                guard let self else { return }
                if let tab = tabs.first(where: { $0.id == id }) {
                    if tab.snapshot != nil { Pictures.shared.took(tab) }
                    tab.wake()
                }
                // The pages either side of it, ready to be walked to. Later:
                // this is told before the change.
                DispatchQueue.main.async { [weak self] in
                    self?.neighbour(1)?.needPicture()
                    self?.neighbour(-1)?.needPicture()
                }
            }
            .store(in: &bag)
        // The page in front may have been ended while the app was away.
        NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                guard let self, !self.retired else { return }
                self.active?.wake()
                self.peek?.tab.wake()
            }
            .store(in: &bag)
        let saved = Session.read(from: Profiles.session(profileID))
        guard !saved.tabs.isEmpty else {
            adopt(makeTab())
            // Not under the welcome: the keyboard came up over it with no
            // field in sight. The welcome opens the field when it's done.
            editing = Prefs.shared.welcomed
            return
        }
        // Every tab comes back with its address, title and picture, and
        // none loads until it's shown: the one in front now, the rest when
        // they're reached. Nine tabs from yesterday cost nothing today.
        // Tabs left alone longer than asked are closed on the way in;
        // pinned ones never.
        let restoring = Browser.restoring(saved, closingAfter: Prefs.shared.autoClose.interval, now: Date())
        var front: Tab?
        for (index, entry) in saved.tabs.enumerated() {
            guard restoring.back.contains(index), let url = URL(string: entry.url) else {
                Snapshots.remove(entry.key ?? "")
                continue
            }
            let tab = makeTab(key: entry.key ?? UUID().uuidString)
            prepare(tab)
            tab.pin = entry.pin
            tab.pinID = entry.pinID
            tab.pinHome = entry.home.flatMap(URL.init(string:))
            tab.pinName = entry.pinName
            tab.pinListed = entry.pinListed
            tab.pinFolder = entry.pinFolder
            tab.seen = entry.seen ?? Date()
            tab.restore(url, title: entry.title, history: entry.history)
            if tab.icon == nil { Favicons.shared.prefetch(url) }
            tabs.append(tab)
            if index == restoring.front { front = tab }
        }
        closed = Session.readClosed(from: Profiles.closed(profileID))
        if let front {
            activeID = front.id
        } else {
            // Left on a new tab (or a private one), or the tab in front was
            // closed for being left alone: back on a new tab, not a pin.
            let fresh = makeTab()
            prepare(fresh)
            tabs.append(fresh)
            activeID = fresh.id
            editing = Prefs.shared.welcomed
        }
        active?.wake()
        // Every profile's pictures stay, not only the ones of this one's tabs.
        let others = Profiles.shared.list.map(\.id).filter { $0 != profileID }.map(Profiles.session)
        Snapshots.prune(keeping: Set(tabs.map(\.key)).union(Session.keys(in: others)))
    }

    /// The page offered to one's own Mac, while Handoff is on.
    private(set) var offering: Offering?

    /// The app going to the background: the page in front is pictured, so it
    /// is what comes back first next time. Everything is on disk before this
    /// returns, the picture as soon as WebKit has taken it.
    func rest() {
        let app = UIApplication.shared
        var task = UIBackgroundTaskIdentifier.invalid
        let end = {
            guard task != .invalid else { return }
            app.endBackgroundTask(task)
            task = .invalid
        }
        task = app.beginBackgroundTask(withName: "put away", expirationHandler: end)
        if let active {
            active.snap { _ in Snapshots.settled(end) }
        } else {
            end()
        }
        remember(now: true)
        history.flush()
        Store.settle()
    }

    // MARK: - tabs

    func newTab(private: Bool = false) {
        // Already on an empty new tab: that one, not another beside it.
        if let here = active, here.isBlank, here.pin == nil, here.isPrivate == `private` {
            chrome.unfold(animated: false)
            typed = ""
            editing = true
            showingTabs = false
            return
        }
        // From the tabs, the page in front is hidden under its picture:
        // pictured again it would come out blank.
        if !showingTabs { active?.capture() }
        let from = active?.id
        let tab = makeTab(private: `private`)
        adopt(tab)
        activeID = tab.id
        madeFrom = from.map { (tab.id, $0) }
        chrome.unfold(animated: false)
        typed = ""
        editing = true
        showingTabs = false
    }

    /// A link from another app.
    func open(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme) else { return }
        if let active, active.isBlank {
            active.go(to: url)
        } else {
            active?.capture()
            let tab = makeTab()
            adopt(tab)
            activeID = tab.id
            tab.go(to: url)
        }
        editing = false
        showingTabs = false
        holding = false
        chrome.unfold(animated: false)
        remember()
    }

    func select(_ tab: Tab) {
        // Picked from the tabs: the page was pictured as it went into its
        // card, and is hidden under that picture now, so pictured again it
        // would come out blank.
        let fromTabs = showingTabs
        showingTabs = false
        guard tab.id != activeID else { return }
        // Gone first, so the page dropped isn't pictured on its way out.
        dropBlank(leaving: tab)
        if !fromTabs { active?.capture() }
        tab.seen = Date()
        activeID = tab.id
        editing = false
        chrome.unfold(animated: false)
        remember()
    }

    /// An untouched new tab goes when another tab is picked: it was only
    /// ever for typing. Called before the other tab comes to the front, so
    /// the new tab's `madeFrom` goes with it as usual (see activeID).
    private func dropBlank(leaving next: Tab) {
        guard let here = active,
              Browser.dropsOnLeaving(blank: here.isBlank, pinned: here.pin != nil, forItself: here.id == next.id)
        else { return }
        tabs.removeAll { $0.id == here.id }
        here.close()
        // The last private tab gone: its cookie jar goes with it, as in close.
        if here.isPrivate, !tabs.contains(where: \.isPrivate) {
            Web.forgetPrivate()
            locked = false
        }
    }

    /// Whether the tab in front goes when another is picked: only an empty
    /// new tab, never a pin (it keeps its place), and not for itself.
    static func dropsOnLeaving(blank: Bool, pinned: Bool, forItself: Bool) -> Bool {
        blank && !pinned && !forItself
    }

    func close(_ tab: Tab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        passingVeils[tab.id] = nil
        typedTo[tab.id] = nil
        // A pinned tab is put down, not closed: the letter keeps its place.
        if tab.pin != nil {
            tab.close()
            let fresh = makeTab()
            prepare(fresh)
            fresh.pin = tab.pin
            fresh.pinID = tab.pinID
            fresh.pinHome = tab.pinHome
            fresh.pinName = tab.pinName
            fresh.pinListed = tab.pinListed
            fresh.pinFolder = tab.pinFolder
            // Back to the page it was pinned at, as a pin in Arc goes home.
            if let url = tab.pinHome ?? tab.address { fresh.go(to: url) }
            tabs[index] = fresh
            if activeID == tab.id { activeID = fresh.id }
            remember()
            return
        }
        bury(tab)
        tab.close()
        tabs.remove(at: index)
        // The last private tab gone: its cookie jar goes with it.
        if tab.isPrivate, !tabs.contains(where: \.isPrivate) { Web.forgetPrivate() }
        // Nothing left to lock: kept on, the next private tab opened locked.
        if !tabs.contains(where: \.isPrivate) { locked = false }
        if tabs.isEmpty {
            activeID = nil
            newTab()
            // Written down as gone, too: left out, the last tab closed was
            // back at the next launch.
            remember()
            return
        }
        if activeID == tab.id {
            let from = madeFrom.flatMap { $0.tab == tab.id ? $0.from : nil }
            activeID = Browser.front(afterClosing: index, among: tabs.map(\.id), madeFrom: from)
        }
        remember()
    }

    /// Which saved tabs come back on launch, by their place in `saved.tabs`,
    /// and which of them goes in front. Tabs left alone longer than `limit`
    /// are closed on the way in, pinned ones never, and so is one whose
    /// address can't be read. The front tab is the one written down as in
    /// front, found by its own place in the list: the tabs closed before it
    /// would move a count along to the next one. `nil` when it didn't come
    /// back, or Search was left on a new or private tab (`active` of -1).
    static func restoring(_ saved: Session.Shape, closingAfter limit: TimeInterval?, now: Date) -> (back: [Int], front: Int?) {
        let back = saved.tabs.indices.filter { index in
            let entry = saved.tabs[index]
            guard URL(string: entry.url) != nil else { return false }
            if let limit, entry.pin == nil, let seen = entry.seen, now.timeIntervalSince(seen) > limit { return false }
            return true
        }
        return (back, back.contains(saved.active) ? saved.active : nil)
    }

    /// The tab that comes to the front when the one in front is closed:
    /// `rest` is what is left, `index` where the closed one stood. A new tab
    /// closed before any other was looked at, empty or not, goes back to the
    /// tab it was made from while that one is still open: that is where you
    /// were, and the new tab stood at the end of the row, beside a tab you
    /// weren't on (the Mac's ⌘T over a pin, then ⌘W). Any other tab closed
    /// gives its place to the next one, or to the one before at the end.
    static func front(afterClosing index: Int, among rest: [Tab.ID], madeFrom: Tab.ID?) -> Tab.ID? {
        if let madeFrom, rest.contains(madeFrom) { return madeFrom }
        guard !rest.isEmpty else { return nil }
        return rest[min(max(0, index), rest.count - 1)]
    }

    /// A closed page, kept to be brought back. Never a private one.
    private func bury(_ tab: Tab) {
        guard !tab.isPrivate, let url = tab.address, url.scheme?.hasPrefix("http") == true else { return }
        closed.insert(Session.Entry(url: url.absoluteString, title: tab.title, pin: nil, key: nil), at: 0)
        if closed.count > 20 { closed.removeLast(closed.count - 20) }
        Session.writeClosed(closed, to: Profiles.closed(profileID))
    }

    /// The last page closed, or the one picked, open again in front.
    func reopen(_ entry: Session.Entry? = nil) {
        guard let entry = entry ?? closed.first, let url = URL(string: entry.url) else {
            say(String(localized: "Nothing to reopen"))
            return
        }
        closed.removeAll { $0.url == entry.url && $0.title == entry.title }
        Session.writeClosed(closed, to: Profiles.closed(profileID))
        // An empty tab in front takes it; otherwise it comes back beside it.
        if let here = active, here.isBlank, !here.isPrivate {
            here.go(to: url)
        } else {
            active?.capture()
            let tab = makeTab()
            prepare(tab)
            let here = activeIndex.map { $0 + 1 } ?? tabs.count
            tabs.insert(tab, at: min(here, tabs.count))
            tab.go(to: url)
            activeID = tab.id
        }
        editing = false
        showingTabs = false
        chrome.unfold(animated: false)
        remember()
    }

    /// The list of closed pages, gone with the history.
    func forgetClosed() {
        closed = []
        Session.writeClosed([], to: Profiles.closed(profileID))
    }

    /// Every tab but the pinned ones.
    func closeAll() {
        let going = tabs.filter { $0.pin == nil }
        for tab in going.reversed() { bury(tab) }
        for tab in going { tab.close() }
        tabs.removeAll { $0.pin == nil }
        Web.forgetPrivate()
        locked = false
        activeID = nil
        newTab()
        remember()
    }

    /// A tab dragged to another place among the others.
    /// The tab in front, picked from the tabs by a drag that's still under
    /// way: the tabs stay, for now.
    func hold(_ tab: Tab) {
        guard tab.id != activeID else { return }
        dropBlank(leaving: tab)
        tab.seen = Date()
        activeID = tab.id
        editing = false
        chrome.unfold(animated: false)
        remember()
    }

    func move(_ tab: Tab, before target: Tab) {
        guard tab.id != target.id,
              let from = tabs.firstIndex(where: { $0.id == tab.id }),
              let to = tabs.firstIndex(where: { $0.id == target.id }),
              (tab.pin == nil) == (target.pin == nil)
        else { return }
        tabs.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        remember()
    }

    func pin(_ tab: Tab) {
        // The sheet lists pins from the tabs; a pin set or taken off is a
        // change to the list even when no tab moves.
        objectWillChange.send()
        // Pins are Personal's, as they are what syncs with the Mac.
        guard tab.pin != nil || profileID == Profile.personalID else {
            say(String(localized: "Pins are kept in Personal"))
            return
        }
        guard tab.pin == nil else {
            tab.pin = nil
            tab.pinID = nil
            tab.pinHome = nil
            tab.pinName = nil
            tab.pinListed = nil
            tab.pinFolder = nil
            remember()
            return
        }
        let host = tab.address.map { Address.host($0) } ?? ""
        tab.pinID = UUID()
        tab.pinHome = tab.address
        tab.pin = host.first.map { String($0).uppercased() } ?? "•"
        if let here = tabs.firstIndex(where: { $0.id == tab.id }) {
            let home = max(0, pinnedCount - 1)
            if here != home {
                tabs.move(fromOffsets: IndexSet(integer: here), toOffset: home > here ? home + 1 : home)
            }
        }
        remember()
    }

    /// A new tab in this profile's store, or in the one store every private
    /// tab shares, whatever the profile.
    func makeTab(private: Bool = false, key: String = UUID().uuidString) -> Tab {
        Tab(configuration: Web.configuration(private: `private`, profile: profileID), isPrivate: `private`, key: key)
    }

    /// A tab made elsewhere (a pin from iCloud), ready to be put in.
    func bring(_ tab: Tab) { prepare(tab) }

    /// The tabs in a new order, from iCloud's pins.
    func setTabs(_ next: [Tab]) {
        for tab in tabs where !next.contains(tab) { tab.close() }
        tabs = next
        if !tabs.contains(where: { $0.id == activeID }) { activeID = tabs.first?.id }
    }

    private func adopt(_ tab: Tab) {
        prepare(tab)
        tabs.append(tab)
        if activeID == nil { activeID = tab.id }
    }

    /// Tells every page what the status bar and the pill cover, so a page's
    /// fixed bar or button at the bottom sits above the pill, as it does
    /// above Safari's, while the page itself still runs under it.
    func cover() {
        for tab in tabs { cover(tab) }
    }

    private func cover(_ tab: Tab) {
        guard safe.bottom > 0 || safe.top > 0 else { return }
        let foot = Metrics.foot(safe.bottom)
        let least = Metrics.footFolded(safe.bottom)
        // As in Safari: what the bar covers follows the bar as it folds, so
        // a page's fixed button at the bottom goes down with it.
        let now = foot - (foot - least) * chrome.cover
        tab.cover(top: safe.top, bottom: now, least: least, most: foot)
    }

    private func prepare(_ tab: Tab) {
        tab.bag = []
        tab.web.navigationDelegate = self
        tab.web.uiDelegate = self
        tab.dnsRetry.sight = { [weak self] tab in
            self?.activeID == tab.id && UIApplication.shared.applicationState != .background
        }
        if !tab.web.gestureRecognizers.orEmpty.contains(where: { $0 is Peeker }) {
            tab.web.addGestureRecognizer(Peeker { [weak self, weak tab] url in
                guard let self, let tab, self.peek == nil, self.zapping == nil, self.tabs.contains(tab) else { return }
                self.peek(url, from: tab)
            })
        }
        let controller = tab.web.configuration.userContentController
        controller.removeScriptMessageHandler(forName: Zap.handler)
        controller.add(ZapRelay(self), name: Zap.handler)
        controller.removeScriptMessageHandler(forName: DuskRelay.name, contentWorld: Dusk.world)
        controller.add(DuskRelay(self), contentWorld: Dusk.world, name: DuskRelay.name)
        cover(tab)
        tab.scrolled = { [weak self, weak tab] event in
            // Not under the field: a page still rolling folded the pill the
            // field had just taken the place of.
            guard let self, let tab, tab.id == self.activeID, !self.editing else { return }
            self.chrome.follow(event)
        }
        tab.$address
            .removeDuplicates { $0.flatMap(Favicons.key) == $1.flatMap(Favicons.key) }
            .sink { [weak tab] url in
                // Another site: its own icon if one is known, its letter if not.
                tab?.icon = url.flatMap { Favicons.shared.cached($0) }
            }
            .store(in: &tab.bag)
        tab.$address
            .dropFirst()
            .sink { [weak self] _ in self?.remember() }
            .store(in: &tab.bag)
        // Dark pages: the page has painted its ground, so it has a look of
        // its own to be seen (see Dusk.look).
        tab.$ground
            .dropFirst()
            .removeDuplicates()
            .sink { [weak self, weak tab] _ in
                guard let self, let tab else { return }
                self.duskLook(tab)
            }
            .store(in: &tab.bag)
    }

    // MARK: - the page's own menu

    /// The article alone, or the page again.
    func read(_ tab: Tab) {
        if tab.reading {
            tab.reading = false
            tab.web.reload()
            return
        }
        tab.web.evaluateJavaScript(Reader.script) { [weak self, weak tab] answer, _ in
            MainActor.assumeIsolated {
                if (answer as? String) == "read" {
                    tab?.reading = true
                } else {
                    Feel.refuse()
                    self?.say(String(localized: "Nothing to read here"))
                }
            }
        }
    }

    /// Ads on or off for the site this tab is on, for this page and every
    /// one after it on the site.
    func shield(_ tab: Tab) {
        guard let host = tab.address?.host()?.lowercased() else { return }
        let off = !Shield.shared.isPaused(on: host)
        Shield.shared.pause(host, off)
        say(off ? String(localized: "Ads allowed on \(Address.host(tab.address!))") : String(localized: "Ads blocked on \(Address.host(tab.address!))"))
        tab.web.reload()
    }

    /// The share sheet, with the page itself among the things shared, so
    /// iOS can offer to add it to the Home Screen.
    func share(_ tab: Tab) {
        guard let url = tab.address else { return }
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = tab.label
        info.outputType = .general
        Present.share([url, tab.web, info, tab.web.viewPrintFormatter()], extra: [PDFActivity(tab: tab)])
    }

    /// The system's own find bar, over the keyboard.
    func find(_ tab: Tab) {
        finding = true
        tab.web.findInteraction?.presentFindNavigator(showingReplace: false)
        // The find bar rides on the keyboard and goes with it. Asked again
        // while it's up, one watch still: the one before would stay forever.
        if let watch = findWatch { NotificationCenter.default.removeObserver(watch) }
        findWatch = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                withAnimation(Motion.quick) { self.finding = false }
                if let watch = self.findWatch { NotificationCenter.default.removeObserver(watch) }
                self.findWatch = nil
            }
        }
    }

    func say(_ words: String, remedy: Remedy? = nil) {
        toastTimer?.cancel()
        withAnimation(Motion.settle) {
            toast = words
            self.remedy = remedy
        }
        let gone = DispatchWorkItem { [weak self] in
            self?.hush()
        }
        toastTimer = gone
        // Long enough to reach for the button, when there is one.
        DispatchQueue.main.asyncAfter(deadline: .now() + (remedy == nil ? 1.7 : 5), execute: gone)
    }

    private func hush() {
        withAnimation(Motion.settle) {
            toast = nil
            remedy = nil
        }
    }

    /// The button beside the word tapped.
    func remedied() {
        toastTimer?.cancel()
        let act = remedy?.act
        hush()
        act?()
    }

    /// Whether every word typed is in a tab's name or address.
    static func matches(_ words: String, title: String, address: URL?) -> Bool {
        words.split(whereSeparator: \.isWhitespace).allSatisfy {
            title.localizedStandardContains($0) || address?.absoluteString.localizedStandardContains($0) == true
        }
    }

    /// Whatever sheet is up, gone: something asked for from outside Lun
    /// comes in front.
    func putSheetsAway() {
        settings = false
        showingBookmarks = false
        showingOthers = false
        showingHistory = false
        showingDownloads = false
        siteSheet = false
    }

    /// A link held and sent to a tab of its own, in front or behind.
    // MARK: - a link held

    /// A link held: its page, live, over the one it's on.
    struct Peek: Identifiable {
        let id = UUID()
        let tab: Tab
        let url: URL
    }
    @Published var peek: Peek?

    func peek(_ url: URL, from opener: Tab?) {
        let tab = makeTab(private: opener?.isPrivate == true)
        prepare(tab)
        // In its card nothing covers it: no clock over its top, no bar
        // over its foot. Put right when it becomes a tab.
        tab.cover(top: 0, bottom: 0, least: 0, most: 0)
        tab.go(to: url)
        unselect(opener)
        Feel.nudge()
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) { peek = Peek(tab: tab, url: url) }
    }

    /// The peeked page kept, as it is, scrolled where it was left: a tab
    /// beside this one, in front or behind.
    func keepPeek(behind: Bool) {
        guard let kept = peek?.tab else { return }
        unselect(active)
        PeekTap.remove(from: kept.web)
        let here = activeIndex.map { $0 + 1 } ?? tabs.count
        tabs.insert(kept, at: min(here, tabs.count))
        cover(kept)
        if behind {
            Feel.tick()
            say(String(localized: "Opened behind"))
        } else {
            active?.capture()
            activeID = kept.id
            chrome.unfold(animated: false)
        }
        // At once: the page is already where it will stay, full screen.
        peek = nil
        remember()
    }

    /// The hold that peeked a link also picked a word under it: let it go.
    /// Again when the peek closes, as iOS may pick it after the peek opens.
    private func unselect(_ tab: Tab?) {
        tab?.web.evaluateJavaScript("window.getSelection && window.getSelection().removeAllRanges()")
    }

    func dropPeek() {
        unselect(active)
        let gone = peek?.tab
        withAnimation(.spring(response: 0.3, dampingFraction: 0.9)) { peek = nil }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { gone?.close() }
    }

    func open(_ url: URL, private: Bool, behind: Bool) {
        let tab = makeTab(private: `private`)
        prepare(tab)
        let here = activeIndex.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: min(here, tabs.count))
        tab.go(to: url)
        if behind {
            Feel.tick()
            say(String(localized: "Opened behind"))
        } else {
            active?.capture()
            activeID = tab.id
            chrome.unfold(animated: false)
        }
        remember()
    }

    // MARK: - the field

    /// The address in front, to paste somewhere else.
    func copyAddress(_ tab: Tab) {
        guard let url = tab.address else { return }
        UIPasteboard.general.url = url
        say(String(localized: "Address copied"))
    }

    /// What was copied: gone to, or searched for.
    func pasteAndGo() {
        let words = UIPasteboard.general.url?.absoluteString ?? UIPasteboard.general.string ?? ""
        guard let url = Address.destination(for: words) else {
            say(String(localized: "Nothing to paste"))
            return
        }
        holding = false
        // A link to a page another tab already has: that tab.
        if let there = tabShowing(words) { return go(toOpen: there) }
        if active == nil { newTab() }
        typingTab()?.go(to: url)
        putAway()
    }

    func edit() {
        // On a page of search results, the words searched for, to correct
        // them; anywhere else, the address.
        typed = active?.address.map {
            Engine.words(in: $0, custom: Prefs.shared.customEngine) ?? Address.pretty($0)
        } ?? ""
        holding = false
        // Open under the field, however it was asked for: left part way by a
        // page still rolling, the bar came back half folded.
        chrome.unfold(animated: false)
        editing = true
    }

    func dismiss() {
        putAway()
    }

    /// The field goes back to being the pill, on the keyboard's own curve,
    /// whichever way it was put away: tapped outside, dragged down, Go, or a
    /// suggestion. Said here rather than left to whoever watches `editing`,
    /// so no way out of the field can skip the animation.
    private func putAway() {
        // The keyboard is let go first, on its own: giving up the caret
        // inside the animated change made SwiftUI settle the field's exit
        // there and then, unanimated (the field vanished in one frame).
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        withAnimation(UIAccessibility.isReduceMotionEnabled ? Motion.quick : Keyboard.curve(0.3)) {
            editing = false
        }
        // What was typed stays while the field fades: emptied now, the
        // placeholder would flash in it on the way out. `edit` and `newTab`
        // set it afresh.
    }

    func submit() {
        let target = ending != nil
            ? Address.destination(for: completed)
            : Address.destination(for: typed)
        guard let url = target else {
            refusals += 1
            return
        }
        // A whole address another tab already has: that tab, as its row
        // on top of the list says, not the page a second time.
        if ending == nil, let there = tabShowing(typed) { return go(toOpen: there) }
        if active == nil { newTab() }
        // Typed as it is, with no scheme, and not finished from the list:
        // the field's guess at an address, not one you confirmed. If it
        // can't be found, it isn't tried again by itself unless you have
        // been there before (DNSRetry).
        let guessed = ending == nil && !typed.contains("://") && Address.url(from: typed) != nil
        let tab = typingTab()
        let load = tab?.go(to: url)
        if guessed { tab?.dnsRetry.typedGuess(url) }
        // An address typed (or finished from what was typed), not a search:
        // kept under the name it was typed by if the site sends you elsewhere.
        // A private tab keeps nothing, so nothing is noted for it.
        if let tab, !tab.isPrivate, ending != nil || Address.url(from: typed) != nil {
            typedTo[tab.id] = (url, Date())
        }
        // Typed without a scheme: the https:// is ours, to take back if
        // there is none there (see didFailProvisionalNavigation).
        if let load, let guess = Address.guessed(from: ending != nil ? completed : typed), guess == url {
            tab?.guessed = (guess, load)
        }
        putAway()
    }

    /// Where what was typed goes: the tab in front, but never a pin. A pin
    /// keeps its own site; a search or an address typed from it opens in a
    /// tab of its own, so the pin isn't left on the results (a tester found
    /// their searches "inside" a pin, with no way back).
    private func typingTab() -> Tab? {
        guard let here = active, here.pin != nil else { return active }
        here.capture()
        let tab = makeTab()
        adopt(tab)
        activeID = tab.id
        // Typed from a pin, it is a new tab made from that pin.
        madeFrom = (tab.id, here.id)
        return tab
    }

    /// A tab picked from the sidebar while a new tab waited for typing: that
    /// blank tab goes, as when an open tab is picked from the suggestions.
    func pickBeside(_ tab: Tab) {
        if editing, let here = active, here.isBlank, here.pin == nil, here.id != tab.id { putAway() }
        dropBlank(leaving: tab)
        select(tab)
    }

    func take(_ offer: Suggestion) {
        if let id = offer.tab, let there = tabs.first(where: { $0.id == id }) {
            return go(toOpen: there)
        }
        typingTab()?.go(to: offer.url)
        putAway()
    }

    /// To a tab already open on what was asked for, from the field.
    private func go(toOpen there: Tab) {
        putAway()
        // A blank tab that was only ever for typing goes.
        if let here = active, here.isBlank, here.id != there.id {
            tabs.removeAll { $0.id == here.id }
            here.close()
        }
        select(there)
    }

    /// The tab, other than this one, that has the page whose address was
    /// typed or pasted whole, tracking tags or not (CleanLink).
    private func tabShowing(_ words: String) -> Tab? {
        let isPage = CleanLink.pageTyped(words)
        let privately = active?.isPrivate ?? false
        return tabs.first { $0.id != activeID && $0.isPrivate == privately && isPage($0.address) }
    }

    private func guess() {
        let words = typed.trimmingCharacters(in: .whitespaces)
        guard !words.isEmpty else {
            offers = []
            searches = []
            ending = nil
            asking?.cancel()
            return
        }
        let open = openTabs(for: words)
        var taken = Set(open.map(\.key))
        let marked = bookmarked(words).filter { !taken.contains($0.key) }
        taken.formUnion(marked.map(\.key))
        let places = history.suggestions(for: typed, limit: 4).filter { !taken.contains($0.key) }
        offers = Array((open + marked + places).prefix(4))
        // Grey after the caret only where Go goes: with the page typed
        // open in a tab, that is the tab, not what history would finish.
        ending = tabShowing(words) != nil ? nil : history.completion(for: typed, among: places)
        suggestSearches(for: words)
    }

    /// Bookmarks whose name or address has the words in it.
    private func bookmarked(_ words: String) -> [Suggestion] {
        let needle = words.lowercased()
        guard needle.count >= 2 else { return [] }
        return Bookmarks.flat(Bookmarks.shared.roots).compactMap { mark -> Suggestion? in
            guard let raw = mark.url, let url = URL(string: raw) else { return nil }
            let key = Address.pretty(url).lowercased()
            let bare = key.hasPrefix("www.") ? String(key.dropFirst(4)) : key
            guard bare.hasPrefix(needle) || bare.contains("." + needle) || mark.title.lowercased().contains(needle)
            else { return nil }
            return Suggestion(key: bare, title: mark.title, url: url)
        }
        .prefix(2)
        .map { $0 }
    }

    /// Tabs already open on what is being typed, other than this one.
    private func openTabs(for words: String) -> [Suggestion] {
        let needle = words.lowercased()
        guard needle.count >= 2 else { return [] }
        let privately = active?.isPrivate ?? false
        // A whole address names its tab too, and that tab comes first: it
        // is the one Go takes.
        let isPage = CleanLink.pageTyped(words)
        var whole: [Suggestion] = []
        var partly: [Suggestion] = []
        for tab in tabs {
            guard tab.id != activeID, tab.isPrivate == privately, let url = tab.address else { continue }
            let key = Address.pretty(url).lowercased()
            let bare = key.hasPrefix("www.") ? String(key.dropFirst(4)) : key
            let offer = Suggestion(key: bare, title: tab.title, url: url, tab: tab.id)
            if isPage(url) {
                whole.append(offer)
            } else if bare.hasPrefix(needle) || bare.contains("." + needle) || tab.title.lowercased().contains(needle) {
                partly.append(offer)
            }
        }
        return Array((whole + partly).prefix(2))
    }

    /// The engine's own suggestions, when they were asked for, and never
    /// from a private tab: what is typed goes to the engine as it is typed.
    private func suggestSearches(for words: String) {
        asking?.cancel()
        let template = Prefs.shared.searchTemplate
        // Searches made before come first, at once, and in a private tab
        // too, as the places do: they never leave the phone.
        let recent = history.searches(for: words, limit: 2).compactMap { phrase in
            Engine.url(for: phrase, template: template).map {
                Suggestion(key: phrase, title: "", url: $0, search: true, recent: true)
            }
        }
        searches = recent
        guard Prefs.shared.engineSuggestions, active?.isPrivate == false,
              Address.url(from: words) == nil,
              let url = Prefs.shared.engine.suggestions(for: words, custom: Prefs.shared.customSuggest)
        else { return }
        let task = URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            let found = data.map(Engine.parseSuggestions) ?? []
            DispatchQueue.main.async {
                guard let self, self.typed.trimmingCharacters(in: .whitespaces) == words else { return }
                let had = Set(recent.map { $0.key.lowercased() })
                let fresh = found.filter { !had.contains($0.lowercased()) }.compactMap { phrase in
                    Engine.url(for: phrase, template: template).map {
                        Suggestion(key: phrase, title: "", url: $0, search: true)
                    }
                }
                self.searches = Array((recent + fresh).prefix(4))
            }
        }
        asking = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard self?.asking === task else { return }
            task.resume()
        }
    }

    // MARK: - between launches

    func remember(now: Bool = false) {
        // Left for another profile: what it wrote then is what it has.
        guard !retired else { return }
        if now {
            Session.write(shape, to: Profiles.session(profileID), now: true)
            Sync.shared.publish(self)
            return
        }
        guard !saving else { return }
        saving = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, !retired else { return }
            saving = false
            Session.write(shape, to: Profiles.session(profileID))
            Sync.shared.publish(self)
        }
    }

    /// Another profile coming to the front in this one's place: its tabs,
    /// closed pages and history written down before this returns, so the
    /// next launch, or this profile chosen again, finds them where they
    /// were. Its pages stop; their pictures stay for when it comes back.
    /// Its private tabs close, as they would with the app.
    func retire() {
        guard !retired else { return }
        if !showingTabs { active?.capture() }
        let file = Profiles.session(profileID)
        Session.write(shape, to: file, now: true)
        Session.writeClosed(closed, to: Profiles.closed(profileID), now: true)
        history.flush()
        // Its last changes go up as its own, before another is in front.
        Sync.shared.publish(self)
        retired = true
        offering?.stop()
        offering = nil
        for tab in tabs { tab.close(keepingPicture: true) }
        peek.map { $0.tab.close() }
        peek = nil
        Web.forgetPrivate()
    }

    /// What is written down: every tab that has a web address, private
    /// ones never.
    private var shape: Session.Shape {
        let kept = tabs.filter { !$0.isPrivate && $0.address?.scheme?.hasPrefix("http") == true }
        return Session.Shape(
            tabs: kept.map { tab in
                Session.Entry(
                    url: tab.address!.absoluteString, title: tab.title, pin: tab.pin, key: tab.key,
                    seen: tab.id == activeID ? Date() : tab.seen,
                    pinID: tab.pinID, home: tab.pinHome?.absoluteString, pinName: tab.pinName,
                    pinListed: tab.pinListed, pinFolder: tab.pinFolder,
                    history: tab.history
                )
            },
            // On an empty tab or a private one, which aren't written down:
            // -1, so the next launch opens on a new tab, not the first pin.
            active: kept.firstIndex { $0.id == activeID } ?? -1
        )
    }
}

extension Browser: WKNavigationDelegate, WKUIDelegate {
    /// The page's process ended (iOS took its memory back while Search sat
    /// in the background): the page comes back where it was, history and all.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        let peeked = peek.flatMap { $0.tab.web === webView ? $0.tab : nil }
        guard let tab = peeked ?? tabs.first(where: { $0.web === webView }) else { return }
        // Out of sight it waits until it's looked at: loaded again in the
        // background, it would only be ended again.
        guard peeked != nil || tab.id == activeID, UIApplication.shared.applicationState != .background else {
            tab.needsReload = true
            return
        }
        // A page that brings its own process down does so each time: said,
        // not loaded over and over until the phone is hot.
        if tab.deaths.tooMany(at: Date()) {
            guard let url = webView.url ?? tab.address else { return }
            tab.failure = Tab.Failure(url: url, reason: String(localized: "This page keeps stopping."))
            return
        }
        tab.revive()
    }

    /// Before each page: the ad blocker goes on or off for the site it's
    /// heading to, so "off for this site" holds for the whole page. Links
    /// that aren't for a browser (mail, phone, the App Store) go to the app
    /// that handles them.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        preferences: WKWebpagePreferences,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy, WKWebpagePreferences) -> Void
    ) {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else {
            decisionHandler(.allow, preferences)
            return
        }
        // In a peek a tap is for opening the page, never for following a
        // link inside it.
        if let peek, peek.tab.web === webView, action.navigationType == .linkActivated {
            decisionHandler(.cancel, preferences)
            return
        }
        if !["http", "https", "about", "data", "blob", "file"].contains(scheme) {
            decisionHandler(.cancel, preferences)
            if action.navigationType == .linkActivated || action.targetFrame?.isMainFrame != false {
                UIApplication.shared.open(url)
            }
            return
        }
        if action.targetFrame?.isMainFrame == true {
            armHiding(webView, for: url)
            // The frames that were told about the last page's darkening go
            // with it.
            duskTab(for: webView)?.duskFrames.removeAll()
            // The computer's version of the site, when it was asked for.
            preferences.preferredContentMode = Sites.shared.prefs(url).desktop == true ? .desktop : .mobile
            // Where the tab's own frame is going, and how: a site that
            // can't be found is tried again only for a plain GET (DNSRetry).
            tabs.first { $0.web === webView }?.dnsRetry.going(
                to: url, method: action.request.httpMethod,
                form: [.formSubmitted, .formResubmitted].contains(action.navigationType))
        }
        decisionHandler(.allow, preferences)
    }

    /// The site's text size and hidden bits, as soon as the page is its own.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        guard let tab = tabs.first(where: { $0.web === webView }) else { return }
        // A page came: no more tries at it, and the page that said it was
        // being tried goes (DNSRetry).
        tab.dnsRetry.stop()
        if tab.failure != nil { tab.failure = nil }
        // A new page says for itself whether it is darkened, if it has the
        // script to; one that hasn't, isn't.
        if tab.dusked {
            tab.dusked = false
            webView.underPageBackgroundColor = nil
        }
        tab.duskNative = nil
        apply(Sites.shared.prefs(tab.address), to: tab)
        tab.readGround()
        tab.readEdge(force: false)
    }

    /// The camera and the microphone: as decided for the site, or asked.
    func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        let site = URL(string: "\(origin.protocol)://\(origin.host)")
        let prefs = Sites.shared.prefs(site)
        let asked: [Choice]
        switch type {
        case .camera: asked = [prefs.camera ?? .ask]
        case .microphone: asked = [prefs.microphone ?? .ask]
        default: asked = [prefs.camera ?? .ask, prefs.microphone ?? .ask]
        }
        if asked.contains(.deny) {
            decisionHandler(.deny)
        } else if asked.allSatisfy({ $0 == .allow }) {
            decisionHandler(.grant)
        } else {
            decisionHandler(.prompt)
        }
    }

    /// What a page can't show is a download.
    func webView(
        _ webView: WKWebView,
        decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
    ) {
        let attachment = (response.response as? HTTPURLResponse)?
            .value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") ?? false
        decisionHandler(response.canShowMIMEType && !attachment ? .allow : .download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        Downloads.shared.take(download, from: self)
        // A tab that only ever held the download has nothing to show: it
        // goes, and the page that offered the file is in front again.
        if let tab = tabs.first(where: { $0.web === webView }), webView.backForwardList.currentItem == nil {
            close(tab)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        Downloads.shared.take(download, from: self)
    }

    /// Holding a link: open it in a new tab here or behind, copy it, share it.
    func webView(
        _ webView: WKWebView,
        contextMenuConfigurationForElement element: WKContextMenuElementInfo,
        completionHandler: @escaping @MainActor (UIContextMenuConfiguration?) -> Void
    ) {
        guard let url = element.linkURL else {
            completionHandler(nil)
            return
        }
        let opener = tabs.first { $0.web === webView }
        // No preview of our own: WebKit shows the page itself above the menu.
        let menu = UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [
                UIAction(title: String(localized: "Open in New Tab"), image: UIImage(systemName: "plus.square.on.square")) { [weak self] _ in
                    self?.open(url, private: opener?.isPrivate ?? false, behind: false)
                },
                UIAction(title: String(localized: "Open Behind"), image: UIImage(systemName: "square.on.square")) { [weak self] _ in
                    self?.open(url, private: opener?.isPrivate ?? false, behind: true)
                },
                UIAction(title: String(localized: "Copy Link"), image: UIImage(systemName: "link")) { _ in
                    UIPasteboard.general.url = url
                },
                UIAction(title: String(localized: "Share…"), image: UIImage(systemName: "square.and.arrow.up")) { _ in
                    Present.share([url])
                },
            ])
        }
        completionHandler(menu)
    }

    /// The preview tapped: the link opens here.
    func webView(
        _ webView: WKWebView,
        contextMenuForElement element: WKContextMenuElementInfo,
        willCommitWithAnimator animator: UIContextMenuInteractionCommitAnimating
    ) {
        guard let url = element.linkURL else { return }
        animator.addCompletion { [weak webView] in
            webView?.load(URLRequest(url: url))
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        let tab = tabs.first { $0.web === webView }
        tab?.reading = false
        // A try at a site that couldn't be found keeps its page up until
        // the try is answered: taken down and put back for each, it blinked.
        if tab?.dnsRetry.flying != true { tab?.failure = nil }
        // See-through while the new page has nothing drawn yet (see Tab).
        webView.isOpaque = false
    }

    /// A page that couldn't be reached: said, with a way to try again.
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        // A bare address typed, and no HTTPS where it led: over http://,
        // once (go forgets the guess), and the pill says Not secure.
        if let tab = tabs.first(where: { $0.web === webView }), let guessed = tab.guessed, guessed.load === navigation,
           let plain = Address.withoutHTTPS(guessed.url, after: error as NSError) {
            tab.go(to: plain)
            return
        }
        failed(webView, error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        failed(webView, error)
    }

    private func failed(_ webView: WKWebView, _ error: Error) {
        if !webView.isLoading { webView.isOpaque = true }
        let error = error as NSError
        // Stopped, replaced by another page, or handed to a download or an
        // app: not failures.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled {
            // A try at a site that couldn't be found, stopped: the last
            // one, and its page goes as any stopped load's does.
            if let tab = tabs.first(where: { $0.web === webView }), tab.dnsRetry.flying, tab.failure != nil {
                tab.dnsRetry.stop()
                tab.failure = nil
            }
            return
        }
        if error.domain == "WebKitErrorDomain", [102, 204].contains(error.code) { return }
        guard let tab = tabs.first(where: { $0.web === webView }) else { return }
        let url = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? tab.address
        guard let url else { return }
        // A site that couldn't be found may be there a moment later, as the
        // phone goes from Wi-Fi to cellular: tried again by itself, and
        // said so (DNSRetry).
        if error.domain == NSURLErrorDomain, DNSRetryPolicy.isLookupFailure(error.code) {
            let again = tab.dnsRetry.failed(url) { history.visited(site: $0) }
            tab.failure = Tab.Failure(url: url, reason: again
                ? String(localized: "This site can't be found. Trying again…")
                : Browser.reason(error))
            return
        }
        tab.dnsRetry.stop()
        tab.failure = Tab.Failure(url: url, reason: Browser.reason(error))
    }

    private static func reason(_ error: NSError) -> String {
        guard error.domain == NSURLErrorDomain else { return error.localizedDescription }
        switch error.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
            return String(localized: "You're offline.")
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return String(localized: "This site can't be found. Check the address.")
        case NSURLErrorTimedOut:
            return String(localized: "The site took too long to answer.")
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateNotYetValid,
             NSURLErrorServerCertificateHasUnknownRoot:
            return String(localized: "The site's secure connection can't be trusted.")
        case NSURLErrorCannotConnectToHost:
            return String(localized: "The site isn't answering.")
        default:
            return error.localizedDescription
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // Drawn: opaque again, so a page without a background of its own
        // stays white under its text, as it was made.
        webView.isOpaque = true
        guard let tab = tabs.first(where: { $0.web === webView }),
              let url = tab.address
        else { return }
        let typed = typedTo.removeValue(forKey: tab.id)
        if !tab.isPrivate {
            // A results page is its words, not a place: every one of them
            // is google.com/search to the places.
            if let words = Engine.words(in: url, custom: Prefs.shared.customEngine) {
                history.record(search: words)
            } else {
                history.record(url, title: tab.title)
            }
            if let typed, History.keeps(typed: typed.url, for: url, after: Date().timeIntervalSince(typed.at)) {
                history.record(typed.url, title: tab.title)
            }
        }
        Favicons.shared.fetch(for: tab)
        tab.readGround()
        // Again once the page is built: a page can set its own text size.
        apply(Sites.shared.prefs(url), to: tab)
        // Dark pages: once it has all come in, for a page that drew its
        // look late.
        duskLook(tab)
    }

    /// A link asking for a new window gets a new tab — a real one, built on
    /// the configuration WebKit hands over, so the page that opened it can
    /// still talk to it ("Sign in with…" windows need `window.opener`).
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // A full-size window a script opens onto another site, from a tap
        // on anything (the "click anywhere" ads of streaming and download
        // sites), is refused while Shield is on for the opener's site. A
        // real link (target=_blank), a form, a sized window (Sign in with…),
        // a blank one the page writes into, and anything on the opener's own
        // site still open as they always did.
        let openerHost = webView.url?.host()?.lowercased()
        if Shield.shared.enabled, !Shield.shared.isPaused(on: openerHost), Browser.popUnder(action, windowFeatures, from: webView.url) {
            let isPrivate = tabs.first { $0.web === webView }?.isPrivate ?? false
            let target = action.request.url
            // Now and then it was wanted: one tap has it back.
            say(String(localized: "Pop-up blocked"), remedy: target.map { url in
                Remedy(title: String(localized: "Open")) { [weak self] in self?.open(url, private: isPrivate, behind: false) }
            })
            return nil
        }
        // The child must not share the opener's content controller: closing
        // the child would strip the opener's scripts (the Mac learned this).
        configuration.userContentController = WKUserContentController()
        // A window opened from a private tab is private too: it shares the
        // opener's store, which WebKit has already put in the configuration.
        let opener = tabs.first { $0.web === webView }
        let tab = Tab(configuration: configuration, isPrivate: opener?.isPrivate ?? false)
        // A page opened it, a peeked one too: its page may close it again
        // (see webViewDidClose).
        tab.opener = opener?.id ?? peek.flatMap { $0.tab.web === webView ? $0.tab.id : nil }
        active?.capture()
        // Next to the tab it came from, as a link opened from the menu is.
        prepare(tab)
        let here = opener.flatMap { o in tabs.firstIndex { $0 === o } }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: min(here, tabs.count))
        activeID = tab.id
        chrome.unfold(animated: false)
        return tab.web
    }

    /// A window a script opens, full size, onto a site other than the
    /// opener's: what an ad that takes over a tap looks like.
    static func popUnder(_ action: WKNavigationAction, _ features: WKWindowFeatures, from opener: URL?) -> Bool {
        if action.navigationType == .linkActivated || action.navigationType == .formSubmitted { return false }
        if features.width != nil || features.height != nil { return false }
        guard let target = action.request.url, let scheme = target.scheme?.lowercased(),
              ["http", "https"].contains(scheme), let there = target.host()?.lowercased()
        else { return false }
        guard let here = opener?.host()?.lowercased() else { return false }
        // Signing in or paying somewhere else, in a window of its own, is
        // what such windows are for.
        let path = target.path().lowercased()
        let signing = ["accounts.", "login.", "auth.", "appleid.", "id.", "signin.", "sso."].contains { there.hasPrefix($0) }
            || ["oauth", "authorize", "/login", "/signin", "/sso", "/auth"].contains { path.contains($0) }
            || ["paypal.com", "stripe.com", "apple.com", "google.com", "microsoftonline.com", "live.com"].contains { site(there) == $0 }
        if signing { return false }
        return site(here) != site(there)
    }

    /// A host's site, near enough: its last two labels, or three under a
    /// two-letter country's second level (bbc.co.uk, not co.uk).
    static func site(_ host: String) -> String {
        let labels = host.split(separator: ".")
        guard labels.count > 2 else { return host }
        let second = labels[labels.count - 2]
        let keep = labels.last!.count == 2 && ["co", "com", "org", "net", "ac", "gov", "edu", "ne", "or"].contains(second) ? 3 : 2
        return labels.suffix(keep).joined(separator: ".")
    }

    /// A page asking to close itself: a sign-in window, once done.
    func webViewDidClose(_ webView: WKWebView) {
        guard let tab = tabs.first(where: { $0.web === webView }),
              Browser.pageMayClose(openedByPage: tab.opener != nil, pinned: tab.pin != nil)
        else { return }
        // Back on the page that opened it, where the sign-in was started,
        // not on the tab that happens to come after it.
        if activeID == tab.id, let home = tabs.first(where: { $0.id == tab.opener }) {
            home.seen = Date()
            activeID = home.id
        }
        close(tab)
    }

    /// Whether a page's own close() takes its tab away. A tab you opened
    /// yourself is not the page's to close: WebKit lets a page close any tab
    /// whose history is one page long, and a sign-in that comes back by
    /// redirects leaves exactly that, so its landing page took the tab away
    /// before the sign-in was kept, and any page could do the same to a tab
    /// just opened (the Mac learned this). Nor a pin, which closing only
    /// sends home. Only a tab a page opened closes itself.
    static func pageMayClose(openedByPage: Bool, pinned: Bool) -> Bool {
        openedByPage && !pinned
    }

    // MARK: - alert, confirm, prompt

    /// What a page asks with alert(), confirm() and prompt(). Left to
    /// itself WebKit takes each one as cancelled: the alert never showed,
    /// confirm() was always false (a site's "Delete this?" did nothing) and
    /// prompt() empty. The Mac answers them the same way (Dialogs.swift).
    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor () -> Void
    ) {
        ask(webView, message, from: frame) { _, _ in completionHandler() }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (Bool) -> Void
    ) {
        ask(webView, message, from: frame, cancel: true) { ok, _ in completionHandler(ok) }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor (String?) -> Void
    ) {
        ask(webView, prompt, from: frame, cancel: true, text: defaultText ?? "") { ok, typed in
            completionHandler(ok ? typed ?? "" : nil)
        }
    }

    /// Asked over the page in front only: one from a tab behind it or a
    /// peek would pass for the page you're looking at, so it's answered as
    /// dismissed at once. So is a page asking again the moment it's
    /// answered, past the third time: an alert in a loop kept the pill out
    /// of reach, and the tab couldn't be closed. It may ask again once it
    /// has let a second go by.
    private func ask(
        _ webView: WKWebView, _ message: String, from frame: WKFrameInfo,
        cancel: Bool = false, text: String? = nil, reply: @escaping (Bool, String?) -> Void
    ) {
        let page = ObjectIdentifier(webView)
        var inARow = 1
        if let last = questions, last.page == page, Date().timeIntervalSince(last.at) < 1 {
            inARow = last.inARow + 1
        }
        guard active?.web === webView, inARow <= 3 else {
            if inARow > 3 { questions = (page, Date(), inARow) }
            reply(false, nil)
            return
        }
        Present.ask(message, from: frame, cancel: cancel, text: text) { [weak self] ok, typed in
            self?.questions = (page, Date(), inARow)
            reply(ok, typed)
        }
    }

    // MARK: - a site's own sign-in

    /// A site behind a name and a password (HTTP Basic, Digest, NTLM): a
    /// staging server, a router. Left to WebKit, it went on without one and
    /// only the site's refusal showed, with no way in. Asked as the Mac asks
    /// it (Dialogs.swift): one wrong answer gets another go, the second is
    /// taken as "not for me". Kept for the session, not remembered. Every
    /// other challenge, a certificate's above all, stays WebKit's own.
    func webView(
        _ webView: WKWebView,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @MainActor (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest,
               NSURLAuthenticationMethodNTLM].contains(space.authenticationMethod), !space.isProxy() else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        // Only the page in front asks, as with alert(): a tab behind asking
        // would pass for the page you're looking at.
        guard active?.web === webView, challenge.previousFailureCount < 2 else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        Present.signIn(challenge) { credential in
            completionHandler(credential == nil ? .cancelAuthenticationChallenge : .useCredential, credential)
        }
    }
}

/// The pill's fold: 0 open, 1 folded down to the site's name.
@MainActor
final class Chrome: ObservableObject {
    @Published private(set) var fold: CGFloat = 0 {
        didSet {
            if fold == 0 { opening = false }
            if fold != oldValue { moved?() }
        }
    }
    /// Where the fold came to rest: folded or open. Pages are told only
    /// when it settles, so a fixed button doesn't jitter with every scroll.
    private(set) var folded = false {
        didSet { if folded != oldValue { settled?() } }
    }
    var settled: (() -> Void)?
    /// Told whenever the fold changes, for what the page is told it covers.
    var moved: (() -> Void)?

    /// How far a page has to travel to fold the pill all the way.
    private let travel: CGFloat = 112
    /// The least time a whole fold takes: a flick covers the way in a
    /// frame, and the pill was small in one step.
    private let quickest: CFTimeInterval = 0.16
    /// How far the page has asked it to fold; the fold is on its way there.
    private var asked: CGFloat = 0
    private var lastScroll: CFTimeInterval?

    func follow(_ event: Scrolled, now: CFTimeInterval = CACurrentMediaTime()) {
        switch event {
        case .by(let delta):
            stopTween()
            let elapsed = lastScroll.map { min(1.0 / 30, max(0, now - $0)) } ?? 1.0 / 60
            lastScroll = now
            // Turned round: from where the pill is, not from where the flick
            // would have had it.
            if (asked - fold) * delta < 0 { asked = fold }
            asked = min(1, max(0, asked + delta / travel))
            let step = CGFloat(elapsed / quickest)
            let next = min(fold + step, max(fold - step, asked))
            // Scrolling back up opens it: the page hears the open cover at
            // once, so its bar is up before the pill grows into it.
            if delta < 0, next < fold, !opening { opening = true; moved?() }
            if delta > 0, opening { opening = false }
            if next != fold { fold = next }
        case .top:
            unfold(animated: true)
        case .rest:
            lastScroll = nil
            let target: CGFloat = asked > 0.5 ? 1 : 0
            asked = target
            folded = target == 1
            guard target != fold else { return }
            tween(to: target)
        }
    }

    func unfold(animated: Bool) {
        lastScroll = nil
        asked = 0
        folded = false
        guard fold != 0 else { stopTween(); return }
        if animated {
            tween(to: 0)
        } else {
            stopTween()
            fold = 0
        }
    }

    // MARK: Settling, a frame at a time
    //
    // Not withAnimation: that set the fold at its end at once, so the page
    // was told its new cover in one step and WebKit moved a site's fixed
    // bar whenever it next laid out, behind the pill as it grew. Stepped
    // per frame, as a scroll steps it, the pill, the blur under it and the
    // page's own bar all follow the one value together.

    private var link: CADisplayLink?
    private var tweenFrom: CGFloat = 0
    private var tweenTo: CGFloat = 0
    private var tweenStart: CFTimeInterval = 0
    private let tweenLength: CFTimeInterval = 0.32

    /// The fold the page is told it's under: open as soon as the pill sets
    /// off to open, where the pill is otherwise.
    ///
    /// WebKit moves a site's fixed bar up (more of the page covered) only
    /// once the cover stops changing, so stepped along with a pill growing
    /// open, the bar stalled and the pill grew into it. Told at once, the bar
    /// is up a frame or two later, before the pill reaches it. Down (folding)
    /// WebKit follows every step, so there the page follows the pill.
    var cover: CGFloat { opening ? 0 : fold }
    /// On its way open, by a tween or by scrolling back up.
    private var opening = false

    private func value(at time: CFTimeInterval) -> CGFloat {
        let t = max(0, min(1, (time - tweenStart) / tweenLength))
        // Ease out, quick away and soft at the end, like the settle spring.
        let eased = 1 - pow(1 - t, 3)
        return tweenFrom + (tweenTo - tweenFrom) * CGFloat(eased)
    }

    private func tween(to target: CGFloat) {
        // Already on its way there (each scroll event near the top asks
        // again): carry on rather than start over.
        if link != nil, tweenTo == target { return }
        tweenFrom = fold
        tweenTo = target
        tweenStart = CACurrentMediaTime()
        let wasOpening = opening
        opening = target < fold
        defer { if opening != wasOpening { moved?() } }
        if link == nil {
            let link = CADisplayLink(target: Tick(self), selector: #selector(Tick.step))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    private func stopTween() {
        link?.invalidate()
        link = nil
    }

    fileprivate func step(_ now: CFTimeInterval) {
        let next = value(at: now)
        let done = now - tweenStart >= tweenLength
        if done { stopTween() }
        if next != fold { fold = next }
    }

    /// The display link holds its target strongly: this holds the chrome
    /// weakly, so neither keeps the other.
    private final class Tick: NSObject {
        weak var chrome: Chrome?
        init(_ chrome: Chrome) { self.chrome = chrome }
        @objc func step(_ link: CADisplayLink) {
            MainActor.assumeIsolated { chrome?.step(link.targetTimestamp) }
        }
    }
}

enum Session {
    struct Entry: Codable, Sendable {
        var url: String
        var title: String
        var pin: String?
        /// The name of its picture on disk.
        var key: String?
        /// When it was last the one in front.
        var seen: Date? = nil
        /// A pin's id, the page it was pinned at, its name: the Mac's.
        var pinID: UUID? = nil
        var home: String? = nil
        var pinName: String? = nil
        /// A row rather than a square, and its pin folder: the Mac's.
        var pinListed: Bool? = nil
        var pinFolder: UUID? = nil
        /// Its back and forward pages, as WebKit keeps them: so a tab
        /// brought back after iOS closed Search still goes back.
        var history: Data? = nil
    }

    struct Shape: Codable, Sendable {
        var tabs: [Entry]
        var active: Int
    }

    /// The tabs as last written down, from a profile's file
    /// (Profiles.session).
    static func read(from file: URL) -> Shape {
        guard let data = try? Data(contentsOf: file),
              let shape = try? JSONDecoder().decode(Shape.self, from: data)
        else { return Shape(tabs: [], active: 0) }
        return shape
    }

    static func readClosed(from file: URL) -> [Entry] {
        guard let data = try? Data(contentsOf: file),
              let list = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }
        return list
    }

    /// `now`: before this returns, for a profile being left, whose next
    /// launch may read it before a write in the background is done.
    static func writeClosed(_ list: [Entry], to file: URL, now: Bool = false) {
        Store.put(list, in: file, now: now)
    }

    static func write(_ shape: Shape, to file: URL, now: Bool = false) {
        Store.put(shape, in: file, now: now)
    }

    /// The names of the pictures the tabs written down in these files keep.
    static func keys(in files: [URL]) -> Set<String> {
        Set(files.flatMap { read(from: $0).tabs.compactMap(\.key) })
    }
}


/// A web link held on a page: found under the finger, then handed on to be
/// peeked. iOS's own link menu is kept off web links (see the page's style),
/// so this is the only thing a hold on one does.
final class Peeker: UILongPressGestureRecognizer, UIGestureRecognizerDelegate {
    private let found: (URL) -> Void

    init(found: @escaping (URL) -> Void) {
        self.found = found
        super.init(target: nil, action: nil)
        minimumPressDuration = 0.4
        delegate = self
        addTarget(self, action: #selector(held))
    }

    @objc private func held() {
        guard state == .began, let web = view as? WKWebView else { return }
        let scroll = web.scrollView
        let at = location(in: scroll)
        let zoom = max(0.01, scroll.zoomScale)
        let x = at.x / zoom, y = at.y / zoom
        let probe = """
        (function (x, y) {
          var e = document.elementFromPoint(x - window.scrollX, y - window.scrollY);
          var a = e && e.closest && e.closest('a[href]');
          return a && /^https?:/.test(a.href) ? a.href : null;
        })(\(x), \(y))
        """
        web.evaluateJavaScript(probe) { [found] result, _ in
            guard let raw = result as? String, let url = URL(string: raw) else { return }
            found(url)
        }
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

private extension Optional where Wrapped == [UIGestureRecognizer] {
    var orEmpty: [UIGestureRecognizer] { self ?? [] }
}
