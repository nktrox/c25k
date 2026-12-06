import Foundation
import Observation
import WatchConnectivity
import os

struct RunRecord: Codable, Identifiable, Hashable, Sendable {
    var id = UUID()
    let dayID: String
    let date: Date
    var activeSeconds: Int
    var distanceMeters: Double?
    var averageHeartRate: Double?
    /// false if the run was ended before the last segment.
    var completed: Bool
    var source: Source
    /// Time and distance of each segment, for the summary (watch runs only).
    var intervals: [IntervalSplit]? = nil

    enum Source: String, Codable, Sendable {
        case watch, manual, phone

        // Unknown values (from a newer build) read as a watch run rather than failing
        // to decode the whole synced state.
        init(from decoder: Decoder) throws {
            self = Source(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .watch
        }
    }

    var planDay: PlanDay? { C25KPlan.day(id: dayID) }
}

struct IntervalSplit: Codable, Hashable, Sendable {
    let kind: SegmentKind
    let seconds: Int
    let meters: Double?
}

enum AudioRoute: String, Codable, CaseIterable, Sendable {
    /// Short voice prompts that duck your music (works with the Music app).
    case prompts
    /// Long-form audio session routed to Bluetooth headphones. Pauses other audio.
    case headphones

    var label: String { self == .prompts ? "Duck music" : "Headphones only" }
}

struct Settings: Codable, Equatable, Sendable {
    var voiceCues = true
    /// Encouragement between the instructions (see Motivation).
    var motivation = true
    var haptics = true
    var audioRoute: AudioRoute = .prompts
    var useMetric = Locale.current.measurementSystem == .metric
    var cueOutput: CueOutput = .auto
    var runOn: RunDevice = .auto
    var modifiedAt = Date.distantPast

    init() {}

    // Tolerant decoding so adding a setting never wipes saved progress.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        voiceCues = try c.decodeIfPresent(Bool.self, forKey: .voiceCues) ?? d.voiceCues
        motivation = try c.decodeIfPresent(Bool.self, forKey: .motivation) ?? d.motivation
        haptics = try c.decodeIfPresent(Bool.self, forKey: .haptics) ?? d.haptics
        audioRoute = try c.decodeIfPresent(AudioRoute.self, forKey: .audioRoute) ?? d.audioRoute
        useMetric = try c.decodeIfPresent(Bool.self, forKey: .useMetric) ?? d.useMetric
        cueOutput = try c.decodeIfPresent(CueOutput.self, forKey: .cueOutput) ?? d.cueOutput
        runOn = try c.decodeIfPresent(RunDevice.self, forKey: .runOn) ?? d.runOn
        modifiedAt = try c.decodeIfPresent(Date.self, forKey: .modifiedAt) ?? d.modifiedAt
    }
}

/// Everything that syncs between phone and watch.
struct SyncState: Codable, Sendable {
    var records: [RunRecord] = []
    var deletedRecordIDs: Set<UUID> = []
    var settings = Settings()
}

@MainActor
@Observable
final class ProgressStore {
    static let shared = ProgressStore()

    private(set) var state: SyncState
    private let bridge = SyncBridge()
    private let defaultsKey = "c25k.state.v1"

    var records: [RunRecord] {
        state.records.filter { !state.deletedRecordIDs.contains($0.id) }.sorted { $0.date > $1.date }
    }

    var settings: Settings {
        get { state.settings }
        set {
            var s = newValue
            s.modifiedAt = .now
            state.settings = s
            persistAndSync()
        }
    }

    func isDone(_ day: PlanDay) -> Bool { records.contains { $0.dayID == day.id && $0.completed } }

    /// The first plan day without a completed run.
    var nextDay: PlanDay? { C25KPlan.days.first { !isDone($0) } }

    var completedCount: Int { C25KPlan.days.filter(isDone).count }

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(SyncState.self, from: data) {
            state = decoded
        } else {
            state = SyncState()
        }
        bridge.latest = try? JSONEncoder().encode(state)
        bridge.onReceive = { [weak self] data in
            Task { @MainActor in self?.merge(data) }
        }
        bridge.onStartRequest = { [weak self] dayID in
            Task { @MainActor in
                if let day = C25KPlan.day(id: dayID) { self?.onStartRequest?(day) }
            }
        }
        bridge.activate()
    }

    // MARK: Mutations

    /// Phone → watch: ask the (just launched) watch app to start this day.
    /// Returns false if the watch app isn't reachable yet.
    func requestWatchStart(_ day: PlanDay) -> Bool { bridge.sendStartRequest(day.id) }

    /// Watch side: called when the phone asks to start a day.
    var onStartRequest: ((PlanDay) -> Void)?

    func add(_ record: RunRecord) {
        guard !state.records.contains(where: { $0.id == record.id }) else { return }
        state.records.append(record)
        persistAndSync()
    }

    func markDone(_ day: PlanDay) {
        add(RunRecord(dayID: day.id, date: .now, activeSeconds: day.totalSeconds, completed: true, source: .manual))
    }

    /// Removes completion for a day so it becomes the next run again. Only completed runs
    /// count as done, so only they go; runs ended early stay in History.
    func markNotDone(_ day: PlanDay) {
        for r in records where r.dayID == day.id && r.completed { state.deletedRecordIDs.insert(r.id) }
        persistAndSync()
    }

    func delete(_ record: RunRecord) {
        state.deletedRecordIDs.insert(record.id)
        persistAndSync()
    }

    func resetAll() {
        for r in state.records { state.deletedRecordIDs.insert(r.id) }
        persistAndSync()
    }

    // MARK: Persistence + sync

    private func persistAndSync() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
        bridge.send(data)
    }

    /// Union of records and tombstones; settings are last-writer-wins.
    private func merge(_ data: Data) {
        guard let remote = try? JSONDecoder().decode(SyncState.self, from: data) else { return }
        var merged = state
        let known = Set(merged.records.map(\.id))
        merged.records += remote.records.filter { !known.contains($0.id) }
        merged.deletedRecordIDs.formUnion(remote.deletedRecordIDs)
        if remote.settings.modifiedAt > merged.settings.modifiedAt { merged.settings = remote.settings }

        let changed = merged.records.count != state.records.count
            || merged.deletedRecordIDs != state.deletedRecordIDs
            || merged.settings != state.settings
        guard changed else { return }
        state = merged
        if let out = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(out, forKey: defaultsKey)
            bridge.latest = out
            // Echo back only if we hold something the other side lacked.
            if merged.records.count > remote.records.count || merged.deletedRecordIDs.count > remote.deletedRecordIDs.count {
                bridge.send(out)
            }
        }
    }
}

/// Thin WatchConnectivity wrapper. Sends the full state as application context
/// (latest-wins, delivered when the counterpart is next reachable — including
/// over Wi-Fi/cellular when the phone is far away).
///
/// A send can be dropped (session not ready, counterpart not yet known), so the
/// latest state is sent again whenever the session activates or the other side
/// comes back. Merging is a union, so repeats are harmless.
final class SyncBridge: NSObject, WCSessionDelegate, @unchecked Sendable {
    var onReceive: (@Sendable (Data) -> Void)?
    private let log = Logger(subsystem: "com.nktrox.c25k", category: "sync")
    private let lock = NSLock()
    private var _latest: Data?

    /// The state as last saved on this device; what a re-send sends.
    var latest: Data? {
        get { lock.withLock { _latest } }
        set { lock.withLock { _latest = newValue } }
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func send(_ data: Data) {
        latest = data
        resend()
    }

    /// Sends the latest state if the session can take it; otherwise it goes on the
    /// next activation or reconnection.
    func resend() {
        guard WCSession.isSupported(), let data = latest else { return }
        let session = WCSession.default
        guard session.activationState == .activated else {
            log.info("Sync deferred: session not active")
            return
        }
        #if os(iOS)
        guard session.isPaired, session.isWatchAppInstalled else {
            log.info("Sync skipped: no paired watch with the app")
            return
        }
        #endif
        // No isCompanionAppInstalled check on the watch: it can read false for a
        // while after launch, and updateApplicationContext is safe to call anyway.
        do {
            try session.updateApplicationContext(["state": data])
        } catch {
            log.error("Sync failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        if let error { log.error("Activation failed: \(error.localizedDescription, privacy: .public)") }
        if let data = session.receivedApplicationContext["state"] as? Data { onReceive?(data) }
        resend()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { resend() }
    }

    #if os(iOS)
    func sessionWatchStateDidChange(_ session: WCSession) { resend() }
    #else
    func sessionCompanionAppInstalledDidChange(_ session: WCSession) { resend() }
    #endif

    func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        if let data = ctx["state"] as? Data { onReceive?(data) }
    }

    // MARK: Start requests (phone → watch, live message; needs the watch app running)

    var onStartRequest: (@Sendable (String) -> Void)?

    func sendStartRequest(_ dayID: String) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable else { return false }
        WCSession.default.sendMessage(["start": dayID], replyHandler: nil)
        return true
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let id = message["start"] as? String { onStartRequest?(id) }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif
}
