import Foundation

/// A run in progress, as last written to disk. The watch and the iPhone each save their
/// own run every few seconds, so one that the app drops (a crash, or being closed) can
/// carry on when it's opened again.
struct SavedRun: Codable, Equatable, Sendable {
    var clock: RunClock.Saved
    var startDate: Date
    /// When this was written: the last moment the run is known to have been going.
    var savedAt: Date
    var distance: Double
    /// Watch: cues were going to the iPhone.
    var speechOnPhone = false
    /// How many times this run has already been picked up again.
    var recoveries = 0
}

enum RunRecovery {
    /// After longer than this, the runner has surely moved on.
    static let maxGap: TimeInterval = 10 * 60
    /// A run that keeps bringing the app down is saved rather than resumed again.
    static let maxRecoveries = 3

    /// Whether to carry the run on, rather than save it as it stood.
    static func shouldResume(_ run: SavedRun, now: Date = .now) -> Bool {
        guard let clock = RunClock(run.clock), run.recoveries < maxRecoveries else { return false }
        let gap = now.timeIntervalSince(run.savedAt)
        return gap >= 0 && gap <= maxGap && !clock.timeline.isFinished(at: clock.elapsed(at: now))
    }

    /// The run as it stood when last saved. Nothing after that is assumed, so it only
    /// counts as completed if it had already got to the end.
    static func record(of run: SavedRun, source: RunRecord.Source, averageHeartRate: Double? = nil) -> RunRecord? {
        guard var clock = RunClock(run.clock) else { return nil }
        let completed = clock.timeline.isFinished(at: clock.elapsed(at: run.savedAt) + 1)
        let active = clock.stop(at: run.savedAt)
        return RunRecord(dayID: clock.plan.id, date: run.startDate, activeSeconds: active,
                         distanceMeters: run.distance > 0 ? run.distance : nil,
                         averageHeartRate: averageHeartRate, completed: completed, source: source,
                         intervals: clock.intervals(activeSeconds: active, distance: run.distance))
    }

    // MARK: Storage

    private static let key = "c25k.activeRun.v1"

    static func save(_ run: SavedRun) {
        guard let data = try? JSONEncoder().encode(run) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func load() -> SavedRun? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(SavedRun.self, from: $0) }
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}
