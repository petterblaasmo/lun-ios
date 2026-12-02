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
            default:
                break
            }
        }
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

      window.__lunFill = function (v) {
        var at = document.activeElement;
        if (!kind(at)) return 0;
        var filled = 0;
        group(at).forEach(function (f) {
          var el = f[0], k = f[1];
          if (el !== at && el.value && el.tagName !== "SELECT") return;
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
