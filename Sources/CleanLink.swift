import Foundation

/// An address without the parameters that only say where a click came from,
/// so a link pasted with its utm_ tags is known as the page a tab already
/// has. The Mac's list and rules, kept the same on purpose: a parameter that
/// might do something for the page stays, unknown ones stay, and so do the
/// others' order, their encoding and the part after #. An address that
/// carries a signature is left as it is, since taking anything out of it
/// would break it. Nothing is looked up: it all happens here, on the text.
enum CleanLink {
    /// Names that track and do nothing else, on any site. `utm_` covers
    /// every one of Google Analytics' campaign tags.
    static let tracking: Set<String> = [
        "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "yclid",
        "twclid", "ttclid", "mc_eid", "igshid", "igsh", "_hsenc", "_hsmi", "mkt_tok",
    ]

    /// Names that track on some sites and may mean something on others: a
    /// YouTube or Spotify share's `si` is who shared it.
    static let trackingOn: [String: Set<String>] = [
        "si": ["youtube.com", "youtu.be", "spotify.com"],
    ]

    /// A signed address: S3, Google Cloud, CloudFront and the like.
    static let signatures: Set<String> = [
        "x-amz-signature", "x-goog-signature", "signature", "sig",
    ]

    /// The address without its tracking parameters, or the same address
    /// when there is nothing to take out or it can't be touched safely.
    static func clean(_ url: URL) -> URL {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let query = parts.percentEncodedQuery, !query.isEmpty
        else { return url }
        let host = (parts.host ?? "").lowercased()
        let pieces = query.split(separator: "&", omittingEmptySubsequences: false).map(String.init)
        let names = pieces.map { piece -> String in
            let raw = piece.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
            return (raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? raw).lowercased()
        }
        if names.contains(where: signatures.contains) { return url }
        let kept = zip(pieces, names).filter { !tracks($0.1, on: host) }.map(\.0)
        guard kept.count < pieces.count else { return url }
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept.joined(separator: "&")
        return parts.url ?? url
    }

    static func tracks(_ name: String, on host: String) -> Bool {
        if name.hasPrefix("utm_") || tracking.contains(name) { return true }
        guard let sites = trackingOn[name] else { return false }
        return sites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// Which page an address is: without the part after #, a name and
    /// password, or the case of its scheme and host. The spelling and
    /// encoding of the path and query are kept as they are.
    static func identity(for url: URL) -> String {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = parts.host?.lowercased()
        parts.user = nil
        parts.password = nil
        parts.fragment = nil
        // An absent path and a lone slash have always meant the same home page.
        if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
        return parts.string ?? url.absoluteString
    }

    /// Whether a tab's address is the page whose address was typed or
    /// pasted whole. The site and path that words are matched against have
    /// no scheme and no query, so a pasted link found nothing and its page
    /// was opened a second time. Compared without tracking parameters on
    /// both sides. A link to a part of the page (#section) is that page
    /// only in a tab at the same part, since switching to the tab wouldn't
    /// go there.
    static func pageTyped(_ typed: String) -> (URL?) -> Bool {
        guard let url = Address.url(from: typed) else { return { _ in false } }
        let page = identity(for: clean(url))
        return { open in
            guard let open, identity(for: clean(open)) == page else { return false }
            return url.fragment == nil || url.fragment == open.fragment
        }
    }
}
