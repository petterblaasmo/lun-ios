import Foundation
import MachO

/// Whether this build may use Lun's iCloud container. CloudKit stops the app
/// at the first touch of a container it isn't signed for, so a copy somebody
/// built themselves crashed as sync was turned on, or its data deleted.
enum CloudAccess {
    static let granted: Bool = {
        #if targetEnvironment(simulator)
        return names(Sync.containerID, in: simulated())
        #else
        // Only a build put on a phone from Xcode carries its profile; the App
        // Store's and TestFlight's don't, and those are Lun's own.
        guard let file = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else { return true }
        return names(Sync.containerID, in: try? Data(contentsOf: file))
        #endif
    }()

    /// Whether the entitlements in `data`, a property list with a signature
    /// round it or not, name the container.
    static func names(_ container: String, in data: Data?) -> Bool {
        guard let data, let start = data.range(of: Data("<plist".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let list = try? PropertyListSerialization.propertyList(
                  from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return false }
        let entitlements = list["Entitlements"] as? [String: Any] ?? list
        let containers = entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
        return containers.contains(container)
    }

    #if targetEnvironment(simulator)
    /// A simulator build has no profile: its entitlements are in the
    /// program itself, when it was signed at all.
    private static func simulated() -> Data? {
        // Not always the first image: under the tests something else is.
        guard let header = (0..<_dyld_image_count()).lazy.compactMap({ _dyld_get_image_header($0) })
            .first(where: { $0.pointee.filetype == MH_EXECUTE }) else { return nil }
        var size: UInt = 0
        let start = header.withMemoryRebound(to: mach_header_64.self, capacity: 1) {
            getsectiondata($0, "__TEXT", "__entitlements", &size)
        }
        return start.map { Data(bytes: $0, count: Int(size)) }
    }
    #endif
}
