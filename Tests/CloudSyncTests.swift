import XCTest
@testable import C25K

/// Stands in for iCloud key-value storage.
private final class FakeCloud: KeyValueCloud {
    var values: [String: Data] = [:]
    var writes = 0
    func data(forKey key: String) -> Data? { values[key] }
    func set(_ value: Any?, forKey key: String) { values[key] = value as? Data; writes += 1 }
    func synchronize() -> Bool { true }
}

final class CloudSyncTests: XCTestCase {
    private var savedSetting: Any?

    override func setUp() {
        savedSetting = UserDefaults.standard.object(forKey: CloudSync.enabledKey)
        CloudSync.isEnabled = true
    }

    override func tearDown() {
        UserDefaults.standard.set(savedSetting, forKey: CloudSync.enabledKey)
    }

    private func run(_ day: String) -> RunRecord {
        RunRecord(dayID: day, date: Date(timeIntervalSince1970: 1_000_000), activeSeconds: 1800,
                  completed: true, source: .watch)
    }

    private func encode(_ s: SyncState) -> Data { try! JSONEncoder().encode(s) }

    /// One iPhone as ProgressStore runs it: merge what arrives, send back what iCloud lacks.
    private final class Phone {
        var state: SyncState
        let sync: CloudSync
        init(_ state: SyncState, cloud: FakeCloud) {
            self.state = state
            sync = CloudSync(store: cloud)
            sync.onReceive = { [unowned self] data in
                let remote = try! JSONDecoder().decode(SyncState.self, from: data)
                self.state.merge(remote)
                if self.state.hasNews(for: remote) { self.sync.push(try! JSONEncoder().encode(self.state)) }
            }
        }
        func start() {
            sync.start()
            sync.push(try! JSONEncoder().encode(state))
        }
    }

    func testDefaultsToOn() {
        UserDefaults.standard.removeObject(forKey: CloudSync.enabledKey)
        XCTAssertTrue(CloudSync.isEnabled)
    }

    func testNewPhoneGetsItsRunsBack() {
        let cloud = FakeCloud()
        let old = Phone(SyncState(records: [run("w1d1"), run("w1d2")]), cloud: cloud)
        old.start()
        let new = Phone(SyncState(), cloud: cloud)
        new.start()
        XCTAssertEqual(Set(new.state.records.map(\.dayID)), ["w1d1", "w1d2"])
    }

    func testTwoPhonesCombineRatherThanOverwrite() {
        let cloud = FakeCloud()
        let a = Phone(SyncState(records: [run("w1d1")]), cloud: cloud)
        a.start()
        let b = Phone(SyncState(records: [run("w1d2")]), cloud: cloud)
        b.start()
        let inCloud = try! JSONDecoder().decode(SyncState.self, from: cloud.values[CloudSync.key]!)
        XCTAssertEqual(Set(inCloud.records.map(\.dayID)), ["w1d1", "w1d2"])
        a.sync.fetch()
        XCTAssertEqual(Set(a.state.records.map(\.dayID)), ["w1d1", "w1d2"])
    }

    func testDeletionsAreNotUndoneByTheCloudCopy() {
        let cloud = FakeCloud()
        let gone = run("w1d1")
        let phone = Phone(SyncState(records: [gone]), cloud: cloud)
        phone.start()
        phone.state.erase([gone.id])
        phone.sync.push(encode(phone.state))
        phone.sync.fetch()
        XCTAssertTrue(phone.state.records.isEmpty)
        let other = Phone(SyncState(records: [gone]), cloud: cloud)   // an old copy elsewhere
        other.start()
        XCTAssertTrue(other.state.records.isEmpty)
    }

    func testOffMeansNothingIsReadOrWritten() {
        let cloud = FakeCloud()
        cloud.values[CloudSync.key] = encode(SyncState(records: [run("w1d1")]))
        CloudSync.isEnabled = false
        let phone = Phone(SyncState(records: [run("w2d1")]), cloud: cloud)
        phone.start()
        XCTAssertEqual(phone.state.records.map(\.dayID), ["w2d1"])
        XCTAssertEqual(cloud.writes, 0)
    }

    func testSkipsWritingWhatIsAlreadyThere() {
        let cloud = FakeCloud()
        let sync = CloudSync(store: cloud)
        let data = encode(SyncState(records: [run("w1d1")]))
        sync.push(data); sync.push(data)
        XCTAssertEqual(cloud.writes, 1)
    }

    func testRefusesAValueOverTheLimit() {
        let cloud = FakeCloud()
        CloudSync(store: cloud).push(Data(count: CloudSync.maxBytes + 1))
        XCTAssertEqual(cloud.writes, 0)
    }
}
