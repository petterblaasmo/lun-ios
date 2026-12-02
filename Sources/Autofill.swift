import SwiftUI
import WebKit

// Forms filled with Your Info (MyInfo.swift): name, company, email, phone,
// address. No cards.
//
// A script in every frame, in a world of its own so the page sees none of
// it, watches which field has the caret. When it is one Lun knows (by its
// autocomplete attribute, or failing that by its name, label or
// placeholder, in English, Norwegian, French or German), it tells Lun what
// the field's form asks for, and a Fill button comes up over the keyboard.
// Nothing of yours is in the page until Fill is tapped. Then only that
// form's visible, empty fields get a value, and the one with the caret:
// fields hidden from sight are a known way to take more than was shown.
//
// A form sent with a name or an address in it, in a tab that isn't private,
// brings up Save: what Your Info doesn't have yet goes in, nothing in it is
// changed. A form with a password field is a sign-in, and is left alone.
//
// Off (Settings › Fill Forms), no page gets a line of it.

@MainActor
final class Autofill: NSObject, ObservableObject, WKScriptMessageHandler {
    static let shared = Autofill()
    static let name = "lunFill"
    static let world = WKContentWorld.world(name: "Lun Autofill")

    /// A field with the caret, in a form Lun can fill.
    struct Offer {
        weak var web: WKWebView?
        let frame: WKFrameInfo
        /// What the form asks for that Your Info has, in the order shown.
        let parts: [String]
    }

    @Published private(set) var offer: Offer?

    /// A form just sent had what Your Info hasn't: kept, if Save is tapped.
    struct Ask: Equatable {
        weak var web: WKWebView?
        let info: MyInfo
        /// What Save adds, by name, as Fill says it.
        let parts: [String]

        static func == (a: Ask, b: Ask) -> Bool { a.web === b.web && a.info == b.info }
    }

    @Published private(set) var ask: Ask?
    /// Not now, once: not asked again until Lun is opened afresh.
    private var declined = false
    private var askTimer: DispatchWorkItem?

    static let script = WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: world)

    /// A new tab listens, once: a name registered twice is a hard crash.
    static func attend(_ controller: WKUserContentController) {
        controller.add(shared, contentWorld: world, name: name)
        arm(controller)
    }

    /// Put back whenever a tab's scripts are rebuilt (Shield.tune).
    static func arm(_ controller: WKUserContentController) {
        if Prefs.shared.fillForms { controller.addUserScript(script) }
    }

    nonisolated func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated {
            guard let body = message.body as? [String: Any], let type = body["type"] as? String,
                  let web = message.webView else { return }
            switch type {
            case "focus":
                let kinds = Set(body["kinds"] as? [String] ?? [])
                let parts = Self.parts(of: MyInfoStore.shared.info, for: kinds)
                guard Prefs.shared.fillForms, !parts.isEmpty else { return offer = nil }
                offer = Offer(web: web, frame: message.frameInfo, parts: parts)
            case "blur":
                if offer?.web === web { offer = nil }
            case "seen":
                // Never from a private tab: its data store is the one kept
                // in memory only (Web.privateStore).
                guard Prefs.shared.fillForms, !declined, web.configuration.websiteDataStore.isPersistent,
                      let seen = body["values"] as? [String: String] else { return }
                let now = MyInfoStore.shared.info
                let merged = Self.merge(seen, into: now)
                guard merged != now, Self.worthAsking(Set(seen.keys)) else { return }
                let added = Self.parts(of: merged, for: Self.kinds(addedBy: merged, to: now))
                let fresh = Ask(web: web, info: merged, parts: added)
                guard fresh != ask else { return }
                show(fresh)
            default:
                break
            }
        }
    }

    /// A sign-up for a newsletter (an email alone) isn't asked about: only
    /// a form with a name or an address, or with two kinds of thing.
    static func worthAsking(_ kinds: Set<String>) -> Bool {
        let weighty: Set = ["name", "given", "family", "street", "postal", "city"]
        return !kinds.isDisjoint(with: weighty) || kinds.count >= 2
    }

    /// What a form held, put where Your Info has nothing yet. What it has
    /// is never changed: an order sent to a friend's address leaves yours.
    static func merge(_ seen: [String: String], into info: MyInfo) -> MyInfo {
        var out = info
        func take(_ key: WritableKeyPath<MyInfo, String>, _ kind: String) {
            guard out[keyPath: key].isEmpty, let value = seen[kind]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !value.isEmpty else { return }
            out[keyPath: key] = value
        }
        take(\.givenName, "given")
        take(\.familyName, "family")
        if out.givenName.isEmpty, out.familyName.isEmpty, let whole = seen["name"] {
            // One field for the whole name: the last word is the family's.
            var words = whole.split(separator: " ").map(String.init)
            if let last = words.popLast() {
                out.familyName = words.isEmpty ? "" : last
                out.givenName = words.isEmpty ? last : words.joined(separator: " ")
            }
        }
        take(\.organization, "org")
        take(\.email, "email")
        take(\.phone, "phone")
        take(\.street, "street")
        take(\.street2, "street2")
        take(\.postalCode, "postal")
        take(\.city, "city")
        take(\.region, "region")
        if out.country.isEmpty, let code = [seen["country"], seen["countryText"]].compactMap({ $0 }).lazy.compactMap(regionCode).first {
            out.country = code
        }
        return out
    }

    /// What `merge` filled in, as Fill's kinds.
    static func kinds(addedBy new: MyInfo, to old: MyInfo) -> Set<String> {
        var kinds: Set<String> = []
        if new.fullName != old.fullName { kinds.insert("name") }
        if new.email != old.email { kinds.insert("email") }
        if new.phone != old.phone { kinds.insert("phone") }
        if new.organization != old.organization { kinds.insert("org") }
        if [new.street != old.street, new.street2 != old.street2, new.postalCode != old.postalCode,
            new.city != old.city, new.region != old.region, new.country != old.country].contains(true) {
            kinds.insert("street")
        }
        return kinds
    }

    /// A country as a form gave it, its code or its name, as its code.
    static func regionCode(_ given: String) -> String? {
        let text = given.trimmingCharacters(in: .whitespaces)
        if text.count == 2, Locale(identifier: "en").localizedString(forRegionCode: text.uppercased()) != nil {
            return text.uppercased()
        }
        let wanted = text.lowercased()
        guard !wanted.isEmpty else { return nil }
        for region in Locale.Region.isoRegions where region.identifier.count == 2 {
            for language in ["en", "nb", Locale.current.identifier] {
                if Locale(identifier: language).localizedString(forRegionCode: region.identifier)?.lowercased() == wanted {
                    return region.identifier
                }
            }
        }
        return nil
    }

    private func show(_ fresh: Ask) {
        askTimer?.cancel()
        ask = fresh
        let timer = DispatchWorkItem { [weak self] in self?.ask = nil }
        askTimer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timer)
    }

    /// Save tapped: what was new goes into Your Info.
    func save() {
        guard let ask else { return }
        let now = MyInfoStore.shared.info
        // Your Info may have changed since: only what is still missing.
        var merged = now
        for (key, value) in [(\MyInfo.givenName, ask.info.givenName), (\.familyName, ask.info.familyName),
                             (\.organization, ask.info.organization), (\.email, ask.info.email),
                             (\.phone, ask.info.phone), (\.street, ask.info.street), (\.street2, ask.info.street2),
                             (\.postalCode, ask.info.postalCode), (\.city, ask.info.city),
                             (\.region, ask.info.region), (\.country, ask.info.country)]
        where merged[keyPath: key].isEmpty {
            merged[keyPath: key] = value
        }
        MyInfoStore.shared.info = merged
        askTimer?.cancel()
        self.ask = nil
        Feel.done()
    }

    #if DEBUG
    /// Tests start each form afresh.
    func notNowReset() {
        declined = false
        askTimer?.cancel()
        ask = nil
    }
    #endif

    func notNow() {
        declined = true
        askTimer?.cancel()
        ask = nil
    }

    /// What Fill would put in, by name: the person's name itself, then the
    /// kinds of the rest.
    static func parts(of info: MyInfo, for kinds: Set<String>) -> [String] {
        var parts: [String] = []
        let name = kinds.contains("name") || kinds.contains("given") || kinds.contains("family")
        if name, !info.fullName.isEmpty { parts.append(info.fullName) }
        if kinds.contains("email"), !info.email.isEmpty { parts.append(String(localized: "email")) }
        if kinds.contains("phone"), !info.phone.isEmpty { parts.append(String(localized: "phone")) }
        let address: Set = ["street", "street2", "postal", "city", "region", "country"]
        let hasAddress = [info.street, info.postalCode, info.city, info.region, info.country].contains { !$0.isEmpty }
        if !kinds.isDisjoint(with: address), hasAddress { parts.append(String(localized: "address")) }
        if kinds.contains("org"), !info.organization.isEmpty, parts.isEmpty { parts.append(info.organization) }
        return parts
    }

    /// The button tapped: the form filled, in the frame that asked.
    func fill() {
        guard let offer, let web = offer.web else { return }
        self.offer = nil
        let info = MyInfoStore.shared.info
        let values: [String: Any] = [
            "given": info.givenName, "family": info.familyName, "name": info.fullName,
            "org": info.organization, "email": info.email, "phone": info.phone,
            "street": info.street, "street2": info.street2, "postal": info.postalCode,
            "city": info.city, "region": info.region, "country": info.country,
            "countryNames": Self.countryNames(info.country),
        ]
        web.callAsyncJavaScript("return window.__lunFill(values)", arguments: ["values": values],
                                in: offer.frame, in: Self.world) { _ in }
        Feel.tick()
    }

    /// The country as a form may list it: its name in English, in this
    /// phone's language and in Norwegian.
    static func countryNames(_ code: String) -> [String] {
        guard !code.isEmpty else { return [] }
        let names = ["en", "nb", Locale.current.identifier].compactMap {
            Locale(identifier: $0).localizedString(forRegionCode: code)
        }
        return Array(Set(names))
    }

    /// The whole script: field kinds, the caret watched, and `__lunFill`,
    /// which only this world can call.
    static let source = """
    (function () {
      if (window.__lunFill) return;
      var post = function (m) {
        var h = window.webkit && window.webkit.messageHandlers.\(name);
        if (h) h.postMessage(m);
      };
      var AUTO = {
        "given-name": "given", "family-name": "family", "name": "name", "organization": "org",
        "email": "email", "tel": "phone", "tel-national": "phone",
        "street-address": "street", "address-line1": "street", "address-line2": "street2",
        "postal-code": "postal", "address-level2": "city", "address-level1": "region",
        "country": "country", "country-name": "country"
      };
      // More particular before less: "postal address" is a postal code's.
      var WORDS = [
        ["email", /e-?mail|e-?post/i],
        ["phone", /phone|mobile|mobil|telefon|\\btel\\b|\\btlf\\b/i],
        ["given", /first.?name|given.?name|fname|fornavn|prénom|prenom|vorname/i],
        ["family", /last.?name|family.?name|surname|lname|etternavn|nom de famille|nachname/i],
        ["org", /company|organi[sz]ation|firma|bedrift|entreprise|unternehmen/i],
        ["street2", /address.?(line)?.?2|addr2|adresselinje.?2|complément/i],
        ["postal", /postal|post.?code|\\bzip|postnummer|postnr|code postal|\\bplz\\b/i],
        ["city", /\\bcity|\\btown|poststed|\\bby\\b|ville|\\bstadt|\\bort\\b|\\bsted\\b/i],
        ["region", /\\bstate\\b|province|region|county|fylke|bundesland/i],
        ["country", /country|\\bland\\b|\\bpays\\b/i],
        ["street", /address|street|\\baddr|adresse|gateadresse|\\brue\\b|stra(ß|ss)e/i],
        ["name", /full.?name|your.?name|^name$|\\bnavn\\b|\\bnom\\b|\\bname\\b/i]
      ];
      // Fields that only look like these: signing in, searching, paying.
      var NOT = /user.?name|login|log.?in|brukernavn|password|passord|search|søk|captcha|coupon|promo|voucher|card|cc-|cvc|cvv|iban|account|konto/i;
      var SKIP = { hidden: 1, password: 1, search: 1, checkbox: 1, radio: 1, file: 1, submit: 1, button: 1,
                   reset: 1, image: 1, range: 1, color: 1, date: 1, "datetime-local": 1, month: 1, week: 1, time: 1, number: 1 };

      function labelText(el) {
        var parts = [];
        if (el.labels) for (var i = 0; i < el.labels.length; i++) parts.push(el.labels[i].textContent);
        var by = el.getAttribute("aria-labelledby");
        if (by) by.split(/\\s+/).forEach(function (id) {
          var l = document.getElementById(id); if (l) parts.push(l.textContent);
        });
        return parts.join(" ");
      }

      function kind(el) {
        if (!el || !el.tagName) return null;
        var tag = el.tagName;
        if (tag !== "INPUT" && tag !== "SELECT" && tag !== "TEXTAREA") return null;
        if (tag === "INPUT" && SKIP[(el.type || "text").toLowerCase()]) return null;
        var auto = (el.getAttribute("autocomplete") || "").trim().toLowerCase().split(/\\s+/).pop();
        if (auto && AUTO[auto]) return AUTO[auto];
        if (tag === "INPUT" && el.type === "email") return "email";
        if (tag === "INPUT" && el.type === "tel") return "phone";
        var text = [el.name, el.id, el.getAttribute("placeholder"), el.getAttribute("aria-label"), labelText(el)]
          .filter(Boolean).join(" ").replace(/\\s+/g, " ").slice(0, 300);
        if (!text || NOT.test(text)) return null;
        for (var i = 0; i < WORDS.length; i++) if (WORDS[i][1].test(text)) return WORDS[i][0];
        return null;
      }

      function seen(el) {
        if (el.disabled || el.readOnly) return false;
        var r = el.getBoundingClientRect();
        if (r.width < 4 || r.height < 4) return false;
        var s = getComputedStyle(el);
        return s.visibility !== "hidden" && s.display !== "none" && parseFloat(s.opacity) > 0.1;
      }

      function group(el) {
        var all = el.form ? el.form.elements : document.querySelectorAll("input, select, textarea");
        var out = [];
        for (var i = 0; i < all.length; i++) {
          var k = kind(all[i]);
          if (k && seen(all[i])) out.push([all[i], k]);
        }
        return out;
      }

      document.addEventListener("focusin", function (e) {
        var el = e.target;
        if (!kind(el)) return post({ type: "blur" });
        var kinds = {};
        group(el).forEach(function (f) { kinds[f[1]] = 1; });
        post({ type: "focus", kinds: Object.keys(kinds) });
      }, true);
      document.addEventListener("focusout", function (e) {
        if (kind(e.target)) post({ type: "blur" });
      }, true);

      function setValue(el, value) {
        var proto = el.tagName === "SELECT" ? HTMLSelectElement.prototype
          : el.tagName === "TEXTAREA" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
        // The prototype's own setter: a page's framework (React) watches
        // the element's, and would put its old value back.
        Object.getOwnPropertyDescriptor(proto, "value").set.call(el, value);
        el.dispatchEvent(new Event("input", { bubbles: true }));
        el.dispatchEvent(new Event("change", { bubbles: true }));
      }

      function pick(select, wanted) {
        var want = wanted.map(function (w) { return String(w).trim().toLowerCase(); }).filter(Boolean);
        for (var i = 0; i < select.options.length; i++) {
          var o = select.options[i];
          if (want.indexOf(o.value.trim().toLowerCase()) >= 0 || want.indexOf(o.text.trim().toLowerCase()) >= 0)
            return o.value;
        }
        return null;
      }

      // A form sent: what its fields held, for Save. Not a sign-in's.
      function sent(form) {
        if (!form || !form.elements || form.querySelector("input[type=password]")) return;
        var v = {}, any = false;
        for (var i = 0; i < form.elements.length; i++) {
          var el = form.elements[i], k = kind(el);
          if (!k || !seen(el) || v[k]) continue;
          if (el.tagName === "SELECT") {
            if (el.selectedIndex <= 0) continue;
            v[k] = el.value;
            if (k === "country") v.countryText = el.options[el.selectedIndex].text;
          } else if (el.value && el.value.trim()) {
            v[k] = el.value.trim().slice(0, 200);
          } else continue;
          any = true;
        }
        if (any) post({ type: "seen", values: v });
      }
      document.addEventListener("submit", function (e) { sent(e.target); }, true);
      // Pages that send a form by script never fire submit: its button pressed.
      document.addEventListener("click", function (e) {
        var b = e.target && e.target.closest && e.target.closest("button, input[type=submit]");
        if (b && b.form && (b.type || "submit").toLowerCase() === "submit") sent(b.form);
      }, true);

      window.__lunFill = function (v) {
        var at = document.activeElement;
        if (!kind(at)) return 0;
        var filled = 0;
        group(at).forEach(function (f) {
          var el = f[0], k = f[1];
          if (el !== at && (el.tagName === "SELECT" ? el.selectedIndex > 0 : el.value)) return;
          var value = v[k];
          if (k === "street" && el.tagName === "TEXTAREA" && v.street2) value = v.street + "\\n" + v.street2;
          if (el.tagName === "SELECT") {
            var wanted = k === "country" ? [v.country].concat(v.countryNames || []) : [value];
            value = pick(el, wanted);
          }
          if (!value) return;
          setValue(el, value);
          filled++;
        });
        return filled;
      };
    })();
    """
}

/// The button over the keyboard: what Fill puts in, and Fill.
struct FillButton: View {
    @ObservedObject var autofill = Autofill.shared
    let active: WKWebView?

    var body: some View {
        ZStack { button }
            .animation(Motion.quick, value: autofill.offer?.parts)
    }

    @ViewBuilder private var button: some View {
        if let offer = autofill.offer, offer.web != nil, offer.web === active {
            Button {
                autofill.fill()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle")
                    Text("Fill \(offer.parts.formatted(.list(type: .and)))")
                        .lineLimit(1)
                }
                .font(.scaled(14, weight: .medium))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Glass(shape: Capsule()))
            }
            .buttonStyle(.plain)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

/// After a form is sent: Save what Your Info hasn't, or Not now.
struct SaveInfoPrompt: View {
    @ObservedObject var autofill = Autofill.shared
    let active: WKWebView?

    var body: some View {
        ZStack { prompt }
            .animation(Motion.settle, value: autofill.ask)
    }

    @ViewBuilder private var prompt: some View {
        if let ask = autofill.ask, ask.web != nil, ask.web === active {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.badge.plus")
                    .foregroundStyle(Palette.muted)
                Text("Save \(ask.parts.formatted(.list(type: .and))) for forms?")
                    .font(.scaled(13))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                Spacer(minLength: 4)
                Button("Not Now") { autofill.notNow() }
                    .font(.scaled(13))
                    .foregroundStyle(Palette.muted)
                Button("Save") { autofill.save() }
                    .font(.scaled(13, weight: .semibold))
                    .foregroundStyle(Palette.ink)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(Glass(shape: RoundedRectangle(cornerRadius: 22, style: .continuous)))
            .padding(.horizontal, 12)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
