import XCTest
@testable import C25K

/// iCloud's servers, as key-value storage sees them: each key settles on its newest write.
private final class FakeServer {
    var entries: [String: (value: Any?, time: Int)] = [:]
    var clock = 0
    func tick() -> Int { clock += 1; return clock }
}

/// One device's copy of iCloud key-value storage. Writes stay local until `upload()`, and
/// other devices' writes arrive only with `download()`, in whichever order the test picks.
private final class DeviceCloud: KeyValueCloud {
    let server: FakeServer
    var entries: [String: (value: Any?, time: Int)] = [:]
    var writes = 0
    init(_ server: FakeServer) { self.server = server }

    var dictionaryRepresentation: [String: Any] {
        entries.compactMapValues { $0.value }
    }
    func data(forKey key: String) -> Data? { entries[key]?.value as? Data }
    func set(_ value: Any?, forKey key: String) { entries[key] = (value, server.tick()); writes += 1 }
    func removeObject(forKey key: String) { entries[key] = (nil, server.tick()); writes += 1 }
    func synchronize() -> Bool { true }

    func upload() {
        for (k, e) in entries where (server.entries[k]?.time ?? -1) < e.time { server.entries[k] = e }
    }
    func download() {
        for (k, e) in server.entries where (entries[k]?.time ?? -1) < e.time { entries[k] = e }
    }
}

/// One iPhone, wired as ProgressStore wires CloudSync: merge what arrives, add what iCloud
/// lacks, and save every change.
private final class Phone {
    var state: SyncState
    let cloud: DeviceCloud
    let sync: CloudSync

    init(_ state: SyncState = SyncState(), server: FakeServer) {
        self.state = state
        cloud = DeviceCloud(server)
        sync = CloudSync(store: cloud, deviceID: UUID().uuidString)
        sync.onReceive = { [unowned self] data in
            let remote = try! JSONDecoder().decode(SyncState.self, from: data)
            self.state.merge(remote)
            if self.state.hasNews(for: remote) { self.save() }
        }
    }

    func save() { sync.push(try! JSONEncoder().encode(state)) }
    /// App launch: read what's there, then add ours.
    func launch() { sync.start(); save() }
    /// iCloud delivered other devices' changes (the change notification).
    func received() { cloud.download(); sync.fetch() }

    var days: Set<String> { Set(state.records.map(\.dayID)) }
}

final class CloudSyncTests: XCTestCase {
    private var savedSetting: Any?
    private var server: FakeServer!

    override func setUp() {
        savedSetting = UserDefaults.standard.object(forKey: CloudSync.enabledKey)
        CloudSync.isEnabled = true
        server = FakeServer()
    }

    override func tearDown() {
        UserDefaults.standard.set(savedSetting, forKey: CloudSync.enabledKey)
    }

    private func run(_ day: String) -> RunRecord {
        RunRecord(dayID: day, date: Date(timeIntervalSince1970: 1_000_000), activeSeconds: 1800,
                  completed: true, source: .watch)
    }

    private var serverDays: Set<String> {
        let reader = DeviceCloud(server)
        reader.download()
        return Set((CloudSync(store: reader).cloudState()?.records ?? []).map(\.dayID))
    }

    func testDefaultsToOn() {
        UserDefaults.standard.removeObject(forKey: CloudSync.enabledKey)
        XCTAssertTrue(CloudSync.isEnabled)
    }

    /// The case that matters most: delete the app, reinstall, and the fresh install uploads
    /// before iCloud has delivered the old copy.
    func testReinstallKeepsProgressEvenIfTheDownloadComesLate() {
        let before = Phone(SyncState(records: [run("w1d1"), run("w1d2"), run("w1d3")]), server: server)
        before.launch()
        before.cloud.upload()

        let reinstalled = Phone(server: server)   // empty: nothing downloaded yet
        reinstalled.launch()
        reinstalled.cloud.upload()                 // worst case: it uploads first
        XCTAssertEqual(serverDays, ["w1d1", "w1d2", "w1d3"], "the fresh install wiped iCloud")

        reinstalled.received()
        XCTAssertEqual(reinstalled.days, ["w1d1", "w1d2", "w1d3"])
    }

    func testReinstallWhenTheDownloadComesFirst() {
        let before = Phone(SyncState(records: [run("w1d1")]), server: server)
        before.launch()
        before.cloud.upload()
        let reinstalled = Phone(server: server)
        reinstalled.cloud.download()
        reinstalled.launch()
        XCTAssertEqual(reinstalled.days, ["w1d1"])
    }

    func testARunDoneBeforeTheDownloadArrivesIsKeptAlongsideTheOldOnes() {
        let before = Phone(SyncState(records: [run("w1d1"), run("w1d2")]), server: server)
        before.launch(); before.cloud.upload()
        let reinstalled = Phone(server: server)
        reinstalled.launch()
        reinstalled.state.add(run("w1d3"))         // runs before iCloud catches up
        reinstalled.save()
        reinstalled.cloud.upload()
        reinstalled.received()
        XCTAssertEqual(reinstalled.days, ["w1d1", "w1d2", "w1d3"])
        XCTAssertEqual(serverDays, ["w1d1", "w1d2", "w1d3"])
    }

    func testTwoPhonesCombineRatherThanOverwrite() {
        let a = Phone(SyncState(records: [run("w1d1")]), server: server)
        let b = Phone(SyncState(records: [run("w1d2")]), server: server)
        a.launch(); b.launch()
        b.cloud.upload(); a.cloud.upload()
        a.received(); b.received()
        XCTAssertEqual(a.days, ["w1d1", "w1d2"])
        XCTAssertEqual(b.days, ["w1d1", "w1d2"])
    }

    func testAnErasedRunStaysErasedEvenIfAnOldDeviceWritesItLater() {
        let gone = run("w1d1")
        let a = Phone(SyncState(records: [gone, run("w1d2")]), server: server)
        a.launch(); a.cloud.upload()
        let b = Phone(server: server)
        b.received()                               // b has the run too
        XCTAssertTrue(b.days.contains("w1d1"))

        a.state.erase([gone.id]); a.save(); a.cloud.upload()
        b.state.add(run("w2d1")); b.save()         // b writes before hearing of the erase
        b.cloud.upload()
        b.received()
        XCTAssertEqual(b.days, ["w1d2", "w2d1"])
        XCTAssertEqual(serverDays, ["w1d2", "w2d1"])
    }

    func testResetAllClearsICloudToo() {
        let a = Phone(SyncState(records: [run("w1d1"), run("w1d2")]), server: server)
        a.launch(); a.cloud.upload()
        a.state.erase(a.state.records.map(\.id)); a.save(); a.cloud.upload()
        let reinstalled = Phone(server: server)
        reinstalled.received()
        XCTAssertTrue(reinstalled.state.records.isEmpty)
    }

    func testFreshInstallDefaultsDoNotReplaceChosenSettings() {
        var chosen = SyncState()
        chosen.settings.useMetric = !Settings().useMetric
        chosen.settings.motivation = false
        chosen.settings.modifiedAt = Date(timeIntervalSince1970: 2_000_000)
        let before = Phone(chosen, server: server)
        before.launch(); before.cloud.upload()

        let reinstalled = Phone(server: server)
        reinstalled.launch(); reinstalled.cloud.upload()   // uploads first, with defaults
        reinstalled.received()
        XCTAssertEqual(reinstalled.state.settings.useMetric, chosen.settings.useMetric)
        XCTAssertFalse(reinstalled.state.settings.motivation)
    }

    func testTheNewestSettingsChangeWins() {
        var s1 = SyncState(); s1.settings.motivation = false; s1.settings.modifiedAt = Date(timeIntervalSince1970: 1)
        var s2 = SyncState(); s2.settings.motivation = true; s2.settings.modifiedAt = Date(timeIntervalSince1970: 2)
        let a = Phone(s1, server: server), b = Phone(s2, server: server)
        b.launch(); b.cloud.upload()
        a.launch(); a.cloud.upload()               // older change, uploaded later
        a.received()
        XCTAssertTrue(a.state.settings.motivation)
    }

    func testOffMeansNothingIsReadOrWritten() {
        let before = Phone(SyncState(records: [run("w1d1")]), server: server)
        before.launch(); before.cloud.upload()
        CloudSync.isEnabled = false
        let other = Phone(SyncState(records: [run("w2d1")]), server: server)
        other.launch(); other.received()
        XCTAssertEqual(other.days, ["w2d1"])
        XCTAssertEqual(other.cloud.writes, 0)
    }

    func testSavingAgainWritesNothingNew() {
        let a = Phone(SyncState(records: [run("w1d1")]), server: server)
        a.launch()
        let writes = a.cloud.writes
        a.save(); a.save()
        XCTAssertEqual(a.cloud.writes, writes)
    }

    func testStopsAddingRunsAtTheKeyLimit() {
        let runs = (0..<(CloudSync.maxKeys + 20)).map { _ in run("w1d1") }
        var state = SyncState(records: runs)
        state.settings.modifiedAt = Date(timeIntervalSince1970: 5)
        let a = Phone(state, server: server)
        a.launch()
        XCTAssertEqual(a.cloud.dictionaryRepresentation.count, CloudSync.maxKeys)
    }
}
