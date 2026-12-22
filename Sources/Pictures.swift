import SwiftUI
import UIKit

// How many pictures of pages are kept in memory. A page's picture is the
// whole screen, 15 MB on a large iPhone and more on an iPad; one for every
// tab, read at launch and never let go, came to hundreds of megabytes. Now
// the page in front and the few beside it have theirs whole, a card on
// screen has one as wide as the card, and the rest wait on disk (Snapshots).

@MainActor
final class Pictures {
    static let shared = Pictures()

    /// Whole pictures kept: the page in front, one either side of it for a
    /// walk, and the last ones left.
    static let whole = 5
    /// Card-sized ones kept for cards that aren't on screen, so scrolling
    /// back a little finds them there.
    static let small = 16

    /// Newest last. Held weakly: a closed tab simply drops out.
    private var wholes: [Held] = []
    private var smalls: [Held] = []
    /// The cards on screen, and how wide each is, in pixels.
    private var shown: [Tab.ID: CGFloat] = [:]
    private var warned: NSObjectProtocol?

    private struct Held { weak var tab: Tab? }

    private init() {
        warned = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.letGo() }
        }
    }

    /// A tab has its whole picture, or is looked at again: it is the last
    /// to go.
    func took(_ tab: Tab) {
        Pictures.touch(tab, in: &wholes)
        // A private tab's is nowhere else: it goes only when memory is short.
        let onDisk = wholes.compactMap(\.tab).filter { !$0.isPrivate }
        guard onDisk.count > Pictures.whole else { return }
        for tab in onDisk.prefix(onDisk.count - Pictures.whole) { shrink(tab) }
    }

    func tookSmall(_ tab: Tab) {
        Pictures.touch(tab, in: &smalls)
        trimSmalls(to: Pictures.small)
    }

    /// A card on screen, `width` pixels across.
    func show(_ tab: Tab, width: CGFloat) {
        shown[tab.id] = width
        guard tab.snapshot == nil else { return }
        tab.needSmall(width: width)
    }

    func hide(_ tab: Tab) {
        shown[tab.id] = nil
        trimSmalls(to: Pictures.small)
    }

    func forget(_ tab: Tab) {
        shown[tab.id] = nil
        wholes.removeAll { $0.tab == nil || $0.tab === tab }
        smalls.removeAll { $0.tab == nil || $0.tab === tab }
    }

    /// iOS is short of memory: only what is on screen stays.
    func letGo() {
        for tab in wholes.compactMap(\.tab) where tab.web.window == nil { shrink(tab) }
        trimSmalls(to: 0)
    }

    private func shrink(_ tab: Tab) {
        wholes.removeAll { $0.tab == nil || $0.tab === tab }
        // A private tab's card has nowhere to be read from again.
        tab.shrink(to: shown[tab.id] ?? (tab.isPrivate ? Pictures.cardWidth : nil))
    }

    private func trimSmalls(to most: Int) {
        let idle = smalls.compactMap(\.tab).filter { shown[$0.id] == nil && !$0.isPrivate }
        guard idle.count > most else { return }
        for tab in idle.prefix(idle.count - most) {
            smalls.removeAll { $0.tab == nil || $0.tab === tab }
            tab.dropSmall()
        }
    }

    private static func touch(_ tab: Tab, in list: inout [Held]) {
        list.removeAll { $0.tab == nil || $0.tab === tab }
        list.append(Held(tab: tab))
    }

    /// Half the screen across, in pixels, for a card not on screen now.
    private static var cardWidth: CGFloat { UIScreen.main.bounds.width * UIScreen.main.scale / 2 }
}

/// On a card: its tab's picture is wanted at the card's width while the card
/// is on screen.
struct Pictured: ViewModifier {
    let tab: Tab
    let width: CGFloat
    @Environment(\.displayScale) private var scale

    func body(content: Content) -> some View {
        content
            .onAppear { Pictures.shared.show(tab, width: width * scale) }
            .onChange(of: width * scale) { _, pixels in Pictures.shared.show(tab, width: pixels) }
            .onDisappear { Pictures.shared.hide(tab) }
    }
}
