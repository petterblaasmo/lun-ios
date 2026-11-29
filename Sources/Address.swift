import Foundation

// What you type has to be a place, or it is a search. The same rules as the
// Mac, because a browser that guessed differently on each device would be two
// browsers.
enum Address {
    private static let ours: Set<String> = ["http", "https", "file", "about", "data"]

    static func url(from typed: String) -> URL? {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(" ") else { return nil }

        if let split = text.range(of: "://") {
            let scheme = text[..<split.lowerBound].lowercased()
            guard ours.contains(scheme) else { return nil }
            return URL(string: text)
        }

        let head = text.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        guard !head.contains("@") else { return nil }
        let host = head.split(separator: ":").first.map(String.init) ?? String(head)
        guard looksLikeHost(host) else { return nil }

        let local = host == "localhost" || host.hasPrefix("192.168.") || host.hasPrefix("10.")
        return URL(string: (local ? "http://" : "https://") + text)
    }

    /// The address, when it was typed without a scheme: the https:// in
    /// front of it is then our guess, not the person's word.
    static func guessed(from typed: String) -> URL? {
        guard !typed.contains("://"), let url = url(from: typed), url.scheme == "https" else { return nil }
        return url
    }

    /// A guessed https:// address (above) that failed, over http:// to try
    /// once: a site with no HTTPS otherwise ended on the error page though
    /// it was there to be read. Only when the failure is how a site without
    /// HTTPS fails: nothing answering there, no answer in time, or no secure
    /// connection to be had at all. A certificate that can't be trusted is a
    /// site that has HTTPS with something wrong in it, and http:// must not
    /// paper over that. Nor when the site answered and sent you to another
    /// one that failed: it has HTTPS. Nil for all of those.
    static func withoutHTTPS(_ guessed: URL, after error: NSError) -> URL? {
        let missing = [NSURLErrorCannotConnectToHost, NSURLErrorTimedOut, NSURLErrorSecureConnectionFailed]
        guard error.domain == NSURLErrorDomain, missing.contains(error.code),
              guessed.scheme == "https",
              let failing = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL,
              failing.scheme?.lowercased() == "https",
              failing.host()?.lowercased() == guessed.host()?.lowercased(), failing.port == guessed.port,
              var parts = URLComponents(url: guessed, resolvingAgainstBaseURL: false)
        else { return nil }
        parts.scheme = "http"
        return parts.url
    }

    private static func looksLikeHost(_ host: String) -> Bool {
        if host == "localhost" { return true }
        let numbers = host.split(separator: ".", omittingEmptySubsequences: false)
        if numbers.count == 4, numbers.allSatisfy({ UInt8($0) != nil }) { return true }

        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        guard labels.allSatisfy({ label in
            !label.isEmpty && !label.hasPrefix("-") && !label.hasSuffix("-")
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }) else { return false }

        let tld = labels[labels.count - 1]
        return tld.count >= 2 && tld.allSatisfy { $0.isLetter }
    }

    static func pretty(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        let bare = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path()
        return path.isEmpty || path == "/" ? bare : bare + path
    }

    /// Just the site: what the pill shows.
    static func host(_ url: URL) -> String {
        guard let host = url.host() else { return url.absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// A place if it can be one, a search with the chosen engine if it can't.
    @MainActor static func destination(for typed: String) -> URL? {
        if let place = url(from: typed) { return place }
        return Engine.url(for: typed, template: Prefs.shared.searchTemplate)
    }
}
