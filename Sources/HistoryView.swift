import SwiftUI

/// Where you have been, a day at a time, newest first: to go back to a page,
/// or take one out.
struct HistoryView: View {
    @ObservedObject var browser: Browser
    @ObservedObject private var history: History
    @Environment(\.dismiss) private var done
    @State private var words = ""
    @State private var clearing = false

    init(browser: Browser) {
        self.browser = browser
        history = browser.history
    }

    var body: some View {
        let pages = history.pages(matching: words)
        NavigationStack {
            List {
                ForEach(History.days(pages)) { day in
                    Section {
                        ForEach(day.pages) { page in row(page) }
                            .onDelete { offsets in
                                for page in offsets.map({ day.pages[$0] }) { history.remove(page: page.key) }
                            }
                    } header: { Text(Self.name(day.start)) }
                }
            }
            .overlay {
                if pages.isEmpty {
                    if words.isEmpty {
                        Text("No history yet").foregroundStyle(Palette.muted)
                    } else {
                        ContentUnavailableView.search(text: words)
                    }
                }
            }
            .searchable(text: $words, placement: .navigationBarDrawer(displayMode: .always))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .navigationTitle("History")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear…") { clearing = true }
                        .disabled(history.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { done() } }
            }
            .clearsHistory(of: browser, asking: $clearing)
        }
        .tint(Palette.ink)
    }

    private func row(_ page: History.Page) -> some View {
        Button {
            Feel.tick()
            browser.open(page.url)
            done()
        } label: {
            HStack(spacing: 12) {
                // Only an icon already here: looking back at a site
                // shouldn't send it anything.
                Mark(icon: Favicons.shared.cached(page.url), letter: String(Address.host(page.url).prefix(1)).uppercased(), size: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title.isEmpty ? Address.pretty(page.url) : page.title)
                        .font(.scaled(15)).foregroundStyle(Palette.ink).lineLimit(1)
                    Text(Address.host(page.url)).font(.scaled(12.5)).foregroundStyle(Palette.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text(page.last, format: .dateTime.hour().minute())
                    .font(.scaled(12.5)).monospacedDigit().foregroundStyle(Palette.muted)
            }
            .contentShape(Rectangle())
        }
        .contextMenu {
            Button { browser.open(page.url, private: false, behind: true) } label: {
                Label("Open Behind", systemImage: "square.on.square")
            }
            Button { UIPasteboard.general.url = page.url } label: { Label("Copy Link", systemImage: "link") }
            Button(role: .destructive) { history.remove(page: page.key) } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private static let long: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        formatter.doesRelativeDateFormatting = true
        formatter.formattingContext = .beginningOfSentence
        return formatter
    }()

    static func name(_ day: Date) -> String { long.string(from: day) }
}

/// Asks how much of the history goes, and clears it: from Settings and from
/// History alike.
private struct ClearHistory: ViewModifier {
    let browser: Browser
    @Binding var asking: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog("Clear the history of…", isPresented: $asking, titleVisibility: .visible) {
            Button("The last hour") { clear(since: Date().addingTimeInterval(-3600)) }
            Button("Today") { clear(since: Calendar.current.startOfDay(for: Date())) }
            Button("Today and yesterday") {
                clear(since: Calendar.current.date(byAdding: .day, value: -1, to: Calendar.current.startOfDay(for: Date()))!)
            }
            Button("All time", role: .destructive) { clear(since: nil) }
        }
    }

    /// History from a moment on, or all of it; all of it takes the icons too.
    private func clear(since moment: Date?) {
        if let moment {
            browser.history.forget(since: moment)
        } else {
            browser.history.forget()
            Favicons.shared.forgetAll()
        }
        browser.forgetClosed()
        Feel.tick()
        browser.say(String(localized: "History cleared"))
    }
}

extension View {
    func clearsHistory(of browser: Browser, asking: Binding<Bool>) -> some View {
        modifier(ClearHistory(browser: browser, asking: asking))
    }
}
