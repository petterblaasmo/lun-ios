import WebKit
import XCTest
@testable import Lun

// Profiles as kept on disk: a file and a defaults suite of the test's own,
// never the app's.
@MainActor
final class ProfilesTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("profiles.json") }
    private var suite = ""
    private var defaults = UserDefaults.standard

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ProfilesTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        suite = "ProfilesTests." + UUID().uuidString
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func profiles() -> Profiles { Profiles(file: file, defaults: defaults) }

    func testNoFileIsPersonalAloneAndWritesNothing() {
        let profiles = profiles()
        XCTAssertEqual(profiles.list, [.personal])
        XCTAssertFalse(profiles.several)
        XCTAssertEqual(profiles.currentID, Profile.personalID)
        profiles.rename(Profile.personalID, to: "Personal")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "nothing moves until a second profile is made")
    }

    func testASecondProfileIsWrittenAndReadBack() throws {
        let made = try XCTUnwrap(profiles().add(named: "  Work "))
        XCTAssertEqual(made.name, "Work")
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        let again = profiles()
        XCTAssertEqual(again.list.map(\.id), [Profile.personalID, made.id])
        XCTAssertTrue(again.several)
    }

    func testAnEmptyNameMakesNothing() {
        let profiles = profiles()
        XCTAssertNil(profiles.add(named: "   "))
        XCTAssertEqual(profiles.list.count, 1)
    }

    func testRenamingKeepsTheIdAndIgnoresAnEmptyName() throws {
        let profiles = profiles()
        let made = try XCTUnwrap(profiles.add(named: "Work"))
        profiles.rename(made.id, to: "Job")
        profiles.rename(made.id, to: " ")
        XCTAssertEqual(self.profiles().profile(made.id).name, "Job")
    }

    func testPersonalIsFirstWhateverTheFileSays() throws {
        let other = Profile(id: UUID(), name: "Work")
        let renamed = Profile(id: Profile.personalID, name: "Home")
        try JSONEncoder().encode([other, renamed, other]).write(to: file)
        XCTAssertEqual(profiles().list, [renamed, other], "Personal first, a repeated profile once")
        try Data("not json".utf8).write(to: file)
        XCTAssertEqual(profiles().list, [.personal], "a file that doesn't read is Personal alone")
    }

    func testTheOneInFrontIsKeptAndAGoneOneFallsBackToPersonal() throws {
        let profiles = profiles()
        let made = try XCTUnwrap(profiles.add(named: "Work"))
        profiles.choose(made.id)
        XCTAssertEqual(self.profiles().currentID, made.id)
        profiles.choose(UUID())
        XCTAssertEqual(profiles.currentID, made.id, "an unknown profile is never chosen")
        try FileManager.default.removeItem(at: file)
        XCTAssertEqual(self.profiles().currentID, Profile.personalID)
    }

    func testPersonalKeepsItsFilesAndAnotherHasItsOwn() {
        let id = UUID()
        XCTAssertEqual(Profiles.fileName("session", for: Profile.personalID), "session.json")
        XCTAssertEqual(Profiles.history(Profile.personalID).lastPathComponent, "history.json")
        XCTAssertEqual(Profiles.searches(Profile.personalID).lastPathComponent, "searches.json")
        XCTAssertEqual(Profiles.closed(id).lastPathComponent, "closed-\(id.uuidString).json")
        XCTAssertEqual(Profiles.session(id).lastPathComponent, "session-\(id.uuidString).json")
    }

    func testPersonalKeepsTheDefaultStore() {
        XCTAssertTrue(Profiles.store(Profile.personalID) === WKWebsiteDataStore.default())
    }

    func testATabsStoreIsItsProfilesAndAPrivateTabsIsNoProfiles() {
        let id = UUID()
        XCTAssertTrue(Web.configuration().websiteDataStore === WKWebsiteDataStore.default())
        let other = Web.configuration(profile: id).websiteDataStore
        XCTAssertTrue(other === Profiles.store(id), "one store object per profile")
        XCTAssertEqual(other.identifier, id)
        let hidden = Web.configuration(private: true, profile: id).websiteDataStore
        XCTAssertFalse(hidden.isPersistent)
        XCTAssertTrue(hidden === Web.configuration(private: true).websiteDataStore, "every private tab shares one")
    }

    func testDeletingTakesTheProfileAwayButNeverPersonalOrTheOneInFront() throws {
        let profiles = profiles()
        let work = try XCTUnwrap(profiles.add(named: "Work"))
        let home = try XCTUnwrap(profiles.add(named: "Home"))
        profiles.choose(home.id)
        profiles.delete(Profile.personalID)
        profiles.delete(home.id)
        XCTAssertEqual(profiles.list.map(\.id), [Profile.personalID, work.id, home.id])
        profiles.delete(work.id)
        XCTAssertEqual(self.profiles().list.map(\.id), [Profile.personalID, home.id])
        profiles.choose(Profile.personalID)
        profiles.delete(home.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "Personal alone again: no file")
    }

    func testErasingAProfileRemovesItsFiles() {
        let id = UUID()
        let files = [Profiles.session(id), Profiles.closed(id), Profiles.history(id), Profiles.searches(id)]
        for file in files { FileManager.default.createFile(atPath: file.path, contents: Data("[]".utf8)) }
        Profiles.erase(id)
        for file in files { XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), file.lastPathComponent) }
    }

    func testPersonalsNameIsTheIPhonesUntilRenamed() {
        XCTAssertEqual(Profile.personal.title, String(localized: "Personal"))
        XCTAssertEqual(Profile(id: Profile.personalID, name: "Home").title, "Home")
        XCTAssertEqual(Profile(id: UUID(), name: "work").initial, "W")
    }
}
