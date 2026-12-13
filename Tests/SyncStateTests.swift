import XCTest
@testable import C25K

final class SyncStateTests: XCTestCase {
    private func makeRun(_ day: String = "w1d1", heartRate: Double = 151.25) -> RunRecord {
        RunRecord(dayID: day, date: Date(timeIntervalSince1970: 1_000_000), activeSeconds: 1800,
                  distanceMeters: 3210, averageHeartRate: heartRate, completed: true, source: .watch)
    }

    private func saved(_ state: SyncState) throws -> String {
        String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
    }

    func testErasingARunRemovesItsDetailsFromStorage() throws {
        let gone = makeRun(), kept = makeRun("w1d2", heartRate: 140)
        var state = SyncState(records: [gone, kept])
        XCTAssertTrue(try saved(state).contains("151.25"))
        state.erase([gone.id])
        XCTAssertEqual(state.records, [kept])
        XCTAssertFalse(try saved(state).contains("151.25"))
    }

    func testRunsHiddenByOlderVersionsAreErased() {
        let hidden = makeRun(), kept = makeRun("w1d2")
        var state = SyncState(records: [hidden, kept], deletedRecordIDs: [hidden.id])
        state.eraseDeleted()
        XCTAssertEqual(state.records, [kept])
        XCTAssertEqual(state.deletedRecordIDs, [hidden.id])
    }

    func testADeletionErasesTheOtherDevicesCopy() {
        let r = makeRun()
        var phone = SyncState(records: [r]), watch = phone
        phone.erase([r.id])
        watch.merge(phone)
        XCTAssertTrue(watch.records.isEmpty)
        XCTAssertFalse(watch.hasNews(for: phone))
    }

    func testAnOldCopyCannotBringARunBack() {
        let r = makeRun()
        let staleWatch = SyncState(records: [r])
        var phone = staleWatch
        phone.erase([r.id])
        let erased = phone
        phone.merge(staleWatch)
        phone.add(r)
        XCTAssertEqual(phone, erased)
        XCTAssertTrue(phone.hasNews(for: staleWatch))
    }

    func testMergeKeepsRunsFromBothSidesAndSettles() {
        let a = makeRun(), b = makeRun("w1d2")
        var phone = SyncState(records: [a]), watch = SyncState(records: [b])
        phone.merge(watch)
        XCTAssertTrue(phone.hasNews(for: watch))
        watch.merge(phone)
        XCTAssertEqual(Set(phone.records), [a, b])
        XCTAssertEqual(Set(watch.records), [a, b])
        XCTAssertFalse(watch.hasNews(for: phone))
    }

    /// One side deletes a run while the other adds one, so the number of runs is unchanged.
    func testDeletionAndNewRunCrossing() {
        let old = makeRun(), new = makeRun("w1d2")
        var phone = SyncState(records: [old]), watch = SyncState(records: [old, new])
        phone.erase([old.id])
        phone.merge(watch)
        watch.merge(phone)
        XCTAssertEqual(phone.records, [new])
        XCTAssertEqual(watch.records, [new])
    }
}
