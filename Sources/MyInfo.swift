import SwiftUI
import Security

// Your own name, email, phone and address, for filling in forms.
//
// iOS keeps Safari's AutoFill (the contact card it fills from) to Safari,
// and an app can't read which contact card is yours, so Lun keeps its own
// copy, as Chrome does. Only what you type in Settings › Your Info, or say
// yes to saving from a form, goes in.
//
// Kept in the keychain, for this device only: not in iCloud, not in a
// backup restored to another phone, not with sync on. It is readable while
// the phone is unlocked, as Safari's is, since filling a form asks nothing.

struct MyInfo: Codable, Equatable {
    var givenName = ""
    var familyName = ""
    var organization = ""
    var email = ""
    var phone = ""
    var street = ""
    var street2 = ""
    var postalCode = ""
    var city = ""
    var region = ""
    /// ISO 3166 code ("NO"), so a form in any language can be matched.
    var country = ""

    var isEmpty: Bool { self == MyInfo() }

    var fullName: String {
        [givenName, familyName].filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The country by name, in this phone's language.
    var countryName: String {
        country.isEmpty ? "" : Locale.current.localizedString(forRegionCode: country) ?? country
    }
}

/// What's kept, and the one place it's read and written.
@MainActor
final class MyInfoStore: ObservableObject {
    static let shared = MyInfoStore()

    @Published var info: MyInfo {
        didSet {
            guard info != oldValue else { return }
            Vault.write(info)
        }
    }

    private init() {
        info = Vault.read() ?? MyInfo()
    }

    func erase() {
        info = MyInfo()
        Vault.erase()
    }
}

/// The keychain item: one, JSON, this device only.
enum Vault {
    static let service = "com.lunbrowser.lun.myinfo"
    static let account = "me"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func read() -> MyInfo? {
        var ask = query
        ask[kSecReturnData as String] = true
        ask[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        guard SecItemCopyMatching(ask as CFDictionary, &found) == errSecSuccess,
              let data = found as? Data else { return nil }
        return try? JSONDecoder().decode(MyInfo.self, from: data)
    }

    static func write(_ info: MyInfo) {
        guard !info.isEmpty else { return erase() }
        guard let data = try? JSONEncoder().encode(info) else { return }
        let change: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        if SecItemUpdate(query as CFDictionary, change as CFDictionary) == errSecItemNotFound {
            SecItemAdd(query.merging(change) { $1 } as CFDictionary, nil)
        }
    }

    static func erase() {
        SecItemDelete(query as CFDictionary)
    }
}

/// Settings' row: what's kept, at a glance.
struct MyInfoRow: View {
    @ObservedObject var store = MyInfoStore.shared

    var body: some View {
        NavigationLink {
            MyInfoPage()
        } label: {
            HStack {
                Text("Your Info")
                Spacer()
                Text(store.info.fullName.isEmpty ? store.info.email : store.info.fullName)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }
}

/// The page: the system's own fields, each with the kind iOS knows, so the
/// keyboard's own suggestions can fill this page from your contact card.
struct MyInfoPage: View {
    @ObservedObject var store = MyInfoStore.shared
    @State private var askingErase = false

    private static let countries: [(code: String, name: String)] = Locale.Region.isoRegions
        .map(\.identifier)
        .filter { $0.count == 2 }
        .compactMap { code in Locale.current.localizedString(forRegionCode: code).map { (code, $0) } }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    var body: some View {
        Form {
            Section {
                field("First name", \.givenName, .givenName)
                field("Last name", \.familyName, .familyName)
                field("Company", \.organization, .organizationName)
            }
            Section {
                field("Email", \.email, .emailAddress, keyboard: .emailAddress)
                field("Phone", \.phone, .telephoneNumber, keyboard: .phonePad)
            }
            Section {
                field("Address", \.street, .streetAddressLine1)
                field("Address line 2", \.street2, .streetAddressLine2)
                field("Postal code", \.postalCode, .postalCode)
                field("City", \.city, .addressCity)
                field("State or region", \.region, .addressState)
                Picker("Country", selection: $store.info.country) {
                    Text("None").tag("")
                    ForEach(Self.countries, id: \.code) { Text($0.name).tag($0.code) }
                }
            } footer: {
                Text("Kept on this device only, never in iCloud, and filled into a form only when you tap Fill.")
            }
            if !store.info.isEmpty {
                Section {
                    Button("Delete Your Info", role: .destructive) { askingErase = true }
                }
            }
        }
        .navigationTitle("Your Info")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Lun forgets your name, email, phone and address.",
                            isPresented: $askingErase, titleVisibility: .visible) {
            Button("Delete Your Info", role: .destructive) { store.erase() }
        }
    }

    private func field(_ title: LocalizedStringKey, _ key: WritableKeyPath<MyInfo, String>,
                       _ kind: UITextContentType, keyboard: UIKeyboardType = .default) -> some View {
        TextField(title, text: Binding(
            get: { store.info[keyPath: key] },
            set: { store.info[keyPath: key] = $0 }
        ))
        .textContentType(kind)
        .keyboardType(keyboard)
        .autocorrectionDisabled()
        .textInputAutocapitalization(keyboard == .default ? .words : .never)
    }
}
