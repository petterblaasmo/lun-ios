import CloudKit
import UIKit

// What stands between Sync and iCloud. Sync keeps the rules and hears of
// nothing but record names and JSON; CloudKit is all in CloudKitEngine. So
// the tests can put something else in its place (a folder two devices
// share, as the Mac's ICloudStandIn.swift does) and run Sync whole.

/// CloudKit, or a stand-in for it in the tests. The Mac's ICloudEngine.
@MainActor
protocol SyncEngine: AnyObject {
    /// Made to sync with, and not only to delete everything.
    func begin()
    /// These are owed to iCloud: asked for with `Sync.outgoing` when sent.
    func save(_ keys: [String])
    func delete(_ keys: [String])
    /// Everything new in iCloud: arrives through `Sync.fetched`.
    func fetch() async throws
    func send() async throws
    /// Lun's zone, gone from iCloud for every device.
    func eraseZone() async throws
    func close()
}

extension SyncEngine {
    func begin() {}
}

/// What Sync reads and changes on this iPhone, or a stand-in in the tests.
@MainActor
protocol SyncSide: AnyObject {
    /// Personal's open tabs while another profile is in front.
    func openTabs() -> [DeviceTabs.Page]
    func bookmarks() -> [Bookmark]
    func adopt(bookmarks: [Bookmark])
    /// Before sync takes `losing` out of `bookmarks`: they are kept in a
    /// file on this iPhone (KeptBookmarks.swift). False when they couldn't be.
    func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool
    func settings() -> SharedSettings
    func adopt(settings: SharedSettings)
}

/// This iPhone's own.
@MainActor
final class PhoneSide: SyncSide {
    func openTabs() -> [DeviceTabs.Page] { DeviceTabs.ios(Session.read(from: Profiles.session(Profile.personalID))).tabs }
    func bookmarks() -> [Bookmark] { Bookmarks.shared.roots }
    func adopt(bookmarks: [Bookmark]) { Bookmarks.shared.adopt(bookmarks) }
    func keep(_ bookmarks: [Bookmark], losing: [Bookmark]) -> Bool { KeptBookmarks.keep(bookmarks, losing: losing) }
    func settings() -> SharedSettings { Prefs.shared.shared }
    func adopt(settings: SharedSettings) { Prefs.shared.adopt(settings) }
}

/// CKSyncEngine on the private database, handing everything to Sync. Made
/// only by a build signed for Lun's container (CloudAccess): anywhere else
/// CloudKit stops the app.
@MainActor
final class CloudKitEngine: NSObject, SyncEngine {
    nonisolated static let zoneID = CKRecordZone.ID(zoneName: "Search", ownerName: CKCurrentUserDefaultName)

    private weak var owner: Sync?
    private var engine: CKSyncEngine!
    /// Nothing was ever kept of the zone: it is made first.
    private let new: Bool

    init(owner: Sync, state: CKSyncEngine.State.Serialization?) {
        self.owner = owner
        new = state == nil
        super.init()
        var config = CKSyncEngine.Configuration(
            database: CKContainer(identifier: Sync.containerID).privateCloudDatabase,
            stateSerialization: state, delegate: self
        )
        config.automaticallySync = true
        engine = CKSyncEngine(config)
    }

    func begin() {
        if new { engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudKitEngine.zoneID))]) }
        UIApplication.shared.registerForRemoteNotifications()
    }

    func save(_ keys: [String]) {
        engine.state.add(pendingRecordZoneChanges: keys.map { .saveRecord(CloudKitEngine.id($0)) })
    }

    func delete(_ keys: [String]) {
        engine.state.add(pendingRecordZoneChanges: keys.map { .deleteRecord(CloudKitEngine.id($0)) })
    }

    func fetch() async throws { try await engine.fetchChanges() }

    func send() async throws { try await engine.sendChanges() }

    func eraseZone() async throws {
        engine.state.add(pendingDatabaseChanges: [.deleteZone(CloudKitEngine.zoneID)])
        try await engine.sendChanges()
    }

    func close() { owner = nil }

    // MARK: records

    nonisolated private static func id(_ key: String) -> CKRecord.ID { CKRecord.ID(recordName: key, zoneID: zoneID) }

    /// The server's own fields of a record, so what goes up next isn't
    /// taken for a stranger.
    nonisolated private static func fields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    nonisolated private static func record(fields: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: fields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }

    /// Whether a version of a record is from before another, by the time
    /// iCloud took each. Not known of either: no.
    nonisolated static func isOlder(_ fields: Data?, than other: Data?) -> Bool {
        guard let fields, let other, let one = record(fields: fields)?.modificationDate,
              let two = record(fields: other)?.modificationDate else { return false }
        return one < two
    }

    nonisolated private static func contents(_ record: CKRecord) -> (data: Data, at: Date)? {
        guard let data = record.encryptedValues["data"] as? Data else { return nil }
        return (data, record["at"] as? Date ?? record.modificationDate ?? .distantPast)
    }

    private func fetched(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) {
        // Only from the engine sync runs on: the one `erase` makes with
        // sync off, to delete the zone, would otherwise bring the Mac's
        // pins and bookmarks here on its way.
        guard let owner, owner.engine === self else { return }
        owner.fetched(changes.modifications.compactMap { modification in
            guard let found = CloudKitEngine.contents(modification.record) else { return nil }
            return (modification.record.recordID.recordName, found.data, found.at, CloudKitEngine.fields(of: modification.record))
        }, gone: changes.deletions.map(\.recordID.recordName))
    }

    private func sent(_ changes: CKSyncEngine.Event.SentRecordZoneChanges) {
        guard let owner else { return }
        for record in changes.savedRecords {
            owner.saved(record.recordID.recordName, fields: CloudKitEngine.fields(of: record), data: CloudKitEngine.contents(record)?.data)
        }
        var problem: String?
        for failure in changes.failedRecordSaves {
            let key = failure.record.recordID.recordName
            switch failure.error.code {
            case .serverRecordChanged:
                if let theirs = failure.error.serverRecord {
                    let found = CloudKitEngine.contents(theirs)
                    owner.conflict(key, serverData: found?.data, serverAt: found?.at ?? .distantPast,
                                   fields: CloudKitEngine.fields(of: theirs))
                }
            case .zoneNotFound:
                engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: CloudKitEngine.zoneID))])
                save([key])
            case .unknownItem:
                owner.forgetFields(key)
            case .networkFailure, .networkUnavailable, .serviceUnavailable, .requestRateLimited, .zoneBusy:
                break // the engine tries again by itself
            default:
                // Nothing that fails is quiet: which record, and why.
                problem = Sync.upload(key, failed: failure.error)
            }
        }
        owner.sent(any: !changes.savedRecords.isEmpty, problem: problem)
    }

    private func record(for id: CKRecord.ID) -> CKRecord? {
        guard let out = owner?.outgoing(id.recordName) else { return nil }
        let record = out.fields.flatMap(CloudKitEngine.record(fields:)) ?? CKRecord(recordType: "Item", recordID: id)
        record.encryptedValues["data"] = out.data
        record["at"] = out.at
        return record
    }
}

extension CloudKitEngine: CKSyncEngineDelegate {
    nonisolated func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
        case .stateUpdate(let update):
            await MainActor.run {
                // Turned off and on again meanwhile: the new one's counts.
                guard let owner = self.owner, owner.engine == nil || owner.engine === self else { return }
                owner.state(update.stateSerialization)
            }
        case .accountChange(let change):
            await MainActor.run {
                switch change.changeType {
                case .signIn: self.owner?.account(signedIn: true)
                case .signOut, .switchAccounts: self.owner?.account(signedIn: false)
                @unknown default: break
                }
            }
        case .fetchedDatabaseChanges(let changes):
            let gone = changes.deletions.contains { $0.zoneID == CloudKitEngine.zoneID }
            if gone { await MainActor.run { self.owner?.zoneGone() } }
        case .fetchedRecordZoneChanges(let changes):
            await MainActor.run { self.fetched(changes) }
        case .sentRecordZoneChanges(let changes):
            await MainActor.run { self.sent(changes) }
        default:
            break
        }
    }

    nonisolated func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        guard !pending.isEmpty else { return nil }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { id in
            await MainActor.run { self.record(for: id) }
        }
    }
}
