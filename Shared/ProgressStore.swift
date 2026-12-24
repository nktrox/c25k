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

/// How the watch plays cues. Chosen automatically since 1.2 (see CueRouting); still
/// stored in Settings so versions up to 1.1 can read it.
enum AudioRoute: String, Codable, CaseIterable, Sendable {
    /// Short voice prompts that duck your music (works with the Music app).
    case prompts
    /// Long-form audio session routed to Bluetooth headphones. Pauses other audio.
    case headphones

    var label: String { self == .prompts ? "Duck music" : "Headphones only" }
}

/// How much the voice says during a run.
enum VoiceCues: String, Codable, CaseIterable, Sendable {
    case off
    /// Only when to warm up, run, walk and cool down, and when the workout is complete.
    case reduced
    case on

    var label: String {
        switch self {
        case .off: "Off"
        case .reduced: "Reduced"
        case .on: "On"
        }
    }
}

struct Settings: Codable, Equatable, Sendable {
    var voiceCueLevel: VoiceCues = .on
    /// Whether anything is spoken. Also stored on its own, for versions up to 1.1, which
    /// only know on and off (and treat Reduced as on).
    var voiceCues: Bool { voiceCueLevel != .off }
    /// Encouragement between the instructions (see Motivation).
    var motivation = true
    var haptics = true
    var audioRoute: AudioRoute = .prompts
    var useMetric = Locale.current.measurementSystem == .metric
    var cueOutput: CueOutput = .auto
    var runOn: RunDevice = .auto
    var modifiedAt = Date.distantPast

    init() {}

    private enum CodingKeys: String, CodingKey {
        case voiceCues, voiceCueLevel, motivation, haptics, audioRoute, useMetric, cueOutput, runOn, modifiedAt
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(voiceCues, forKey: .voiceCues)
        try c.encode(voiceCueLevel, forKey: .voiceCueLevel)
        try c.encode(motivation, forKey: .motivation)
        try c.encode(haptics, forKey: .haptics)
        try c.encode(audioRoute, forKey: .audioRoute)
        try c.encode(useMetric, forKey: .useMetric)
        try c.encode(cueOutput, forKey: .cueOutput)
        try c.encode(runOn, forKey: .runOn)
        try c.encode(modifiedAt, forKey: .modifiedAt)
    }

    // Tolerant decoding so adding a setting never wipes saved progress.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Settings()
        // An unknown level (from a newer version) falls back to the plain on/off.
        if let level = try? c.decodeIfPresent(VoiceCues.self, forKey: .voiceCueLevel) {
            voiceCueLevel = level
        } else if let on = try c.decodeIfPresent(Bool.self, forKey: .voiceCues) {
            voiceCueLevel = on ? .on : .off
        } else {
            voiceCueLevel = d.voiceCueLevel
        }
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
struct SyncState: Codable, Equatable, Sendable {
    var records: [RunRecord] = []
    /// IDs of erased runs. Only the random ID is kept, so the other device erases its
    /// copy too and an old copy can't bring the run back.
    var deletedRecordIDs: Set<UUID> = []
    var settings = Settings()

    /// Adds a run unless it's already here or has been erased.
    mutating func add(_ record: RunRecord) {
        guard !deletedRecordIDs.contains(record.id), !records.contains(where: { $0.id == record.id }) else { return }
        records.append(record)
    }

    /// Erases runs, keeping only their IDs.
    mutating func erase(_ ids: some Sequence<UUID>) {
        deletedRecordIDs.formUnion(ids)
        eraseDeleted()
    }

    /// Drops the details of deleted runs. Versions up to 1.1 only hid them.
    mutating func eraseDeleted() {
        records.removeAll { deletedRecordIDs.contains($0.id) }
    }

    /// Union of both sides' runs, minus those erased on either; the newer settings win.
    mutating func merge(_ remote: SyncState) {
        erase(remote.deletedRecordIDs)
        remote.records.forEach { add($0) }
        if remote.settings.modifiedAt > settings.modifiedAt { settings = remote.settings }
    }

    /// Whether `remote` is missing a run or a deletion that this side has.
    func hasNews(for remote: SyncState) -> Bool {
        !deletedRecordIDs.isSubset(of: remote.deletedRecordIDs)
            || !Set(records.map(\.id)).isSubset(of: remote.records.map(\.id))
    }
}

@MainActor
@Observable
final class ProgressStore {
    static let shared = ProgressStore()

    private(set) var state: SyncState { didSet { publishNextRun() } }
    private let bridge = SyncBridge()
    #if os(iOS)
    private let cloud = CloudSync()
    #endif
    private let defaultsKey = "c25k.state.v1"

    var records: [RunRecord] {
        state.records.sorted { $0.date > $1.date }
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

    /// The day after the furthest completed one (see C25KPlan.next).
    var nextDay: PlanDay? { C25KPlan.next(isDone: isDone) }

    var currentWeek: Int { C25KPlan.currentWeek(next: nextDay) }

    func doneCount(inWeek week: Int) -> Int {
        C25KPlan.days.filter { $0.week == week && isDone($0) }.count
    }

    /// The latest completed run of a day, how many times it was completed, and whether
    /// every one of them was only marked done by hand.
    func lastCompleted(for day: PlanDay) -> (date: Date, count: Int, manualOnly: Bool)? {
        let done = records.filter { $0.dayID == day.id && $0.completed }
        guard let latest = done.max(by: { $0.date < $1.date }) else { return nil }
        return (latest.date, done.count, done.allSatisfy { $0.source == .manual })
    }

    var completedCount: Int { C25KPlan.days.filter(isDone).count }

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(SyncState.self, from: data) {
            var cleaned = decoded
            cleaned.eraseDeleted()
            state = cleaned
            if cleaned != decoded, let out = try? JSONEncoder().encode(cleaned) {
                UserDefaults.standard.set(out, forKey: defaultsKey)
            }
        } else {
            state = SyncState()
        }
        bridge.latest = try? JSONEncoder().encode(state)
        bridge.onReceive = { [weak self] data in
            Task { @MainActor in self?.merge(data) }
        }
        bridge.onWatchStateChange = { [weak self] in
            Task { @MainActor in self?.onWatchStateChange?() }
        }
        bridge.onRunBegan = { [weak self] in
            Task { @MainActor in self?.onRunBegan?() }
        }
        bridge.onStartRequest = { [weak self] dayID in
            Task { @MainActor in
                if let day = C25KPlan.day(id: dayID) { self?.onStartRequest?(day) }
            }
        }
        #if DEBUG
        // Simulator testing: `-noSync 1` shows exactly the progress saved on this device.
        let noSync = UserDefaults.standard.bool(forKey: "noSync")
        #else
        let noSync = false
        #endif
        if !noSync { bridge.activate() }
        publishNextRun()
        #if os(iOS)
        cloud.onReceive = { [weak self] data in
            Task { @MainActor in self?.mergeFromCloud(data) }
        }
        if !noSync { startCloud() }
        #endif
    }

    #if os(iOS)
    /// Settings › iCloud. Device-only, so turning it off on one iPhone leaves others alone.
    var iCloudSyncEnabled: Bool {
        get { cloudEnabled }
        set {
            cloudEnabled = newValue
            CloudSync.isEnabled = newValue
            if newValue { startCloud() } else { cloud.stop() }
        }
    }
    private var cloudEnabled = CloudSync.isEnabled

    /// Merges in what iCloud has, then makes sure iCloud has everything here too.
    private func startCloud() {
        cloud.start()
        if let data = try? JSONEncoder().encode(state) { cloud.push(data) }
    }

    private func mergeFromCloud(_ data: Data) {
        guard let remote = try? JSONDecoder().decode(SyncState.self, from: data) else { return }
        var merged = state
        merged.merge(remote)
        if merged != state {
            state = merged
            guard let out = try? JSONEncoder().encode(state) else { return }
            UserDefaults.standard.set(out, forKey: defaultsKey)
            bridge.send(out)   // the watch gets runs restored from iCloud too
        }
        if merged.hasNews(for: remote), let out = try? JSONEncoder().encode(state) { cloud.push(out) }
    }
    #endif

    /// Keeps the widgets in step.
    private func publishNextRun() {
        NextRun(dayID: nextDay?.id, completed: completedCount).publish()
    }

    // MARK: Mutations

    /// Phone → watch: ask the (just launched) watch app to start this day.
    /// Returns false if the watch app isn't reachable yet.
    func requestWatchStart(_ day: PlanDay) -> Bool { bridge.sendMessage("start", day.id) }

    /// Watch side: tells the phone that the run it asked for is going.
    func tellPhoneRunBegan(_ day: PlanDay) { _ = bridge.sendMessage("began", day.id) }

    /// Phone side: called when a watch is paired or unpaired, or its app comes or goes.
    var onWatchStateChange: (() -> Void)?

    /// Phone side: called when the watch says a run began.
    var onRunBegan: (() -> Void)?

    /// Watch side: called when the phone asks to start a day.
    var onStartRequest: ((PlanDay) -> Void)?

    func add(_ record: RunRecord) {
        let before = state
        state.add(record)
        if state != before { persistAndSync() }
    }

    func markDone(_ day: PlanDay) {
        add(RunRecord(dayID: day.id, date: .now, activeSeconds: day.totalSeconds, completed: true, source: .manual))
    }

    /// Removes completion for a day so it becomes the next run again. Only completed runs
    /// count as done, so only they go; runs ended early stay in History.
    func markNotDone(_ day: PlanDay) {
        state.erase(records.filter { $0.dayID == day.id && $0.completed }.map(\.id))
        persistAndSync()
    }

    func delete(_ record: RunRecord) {
        state.erase([record.id])
        persistAndSync()
    }

    func resetAll() {
        state.erase(state.records.map(\.id))
        persistAndSync()
    }

    // MARK: Persistence + sync

    private func persistAndSync() {
        guard let data = try? JSONEncoder().encode(state) else { return }
        UserDefaults.standard.set(data, forKey: defaultsKey)
        bridge.send(data)
        #if os(iOS)
        cloud.push(data)
        #endif
    }

    private func merge(_ data: Data) {
        guard let remote = try? JSONDecoder().decode(SyncState.self, from: data) else { return }
        var merged = state
        merged.merge(remote)
        guard merged != state else { return }
        state = merged
        if let out = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(out, forKey: defaultsKey)
            bridge.latest = out
            #if os(iOS)
            cloud.push(out)   // runs from the watch go to iCloud too
            #endif
            // Echo back only if we hold something the other side lacked.
            if merged.hasNews(for: remote) { bridge.send(out) }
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
    var onWatchStateChange: (@Sendable () -> Void)?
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
        onWatchStateChange?()
        resend()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        if session.isReachable { resend() }
    }

    #if os(iOS)
    func sessionWatchStateDidChange(_ session: WCSession) {
        onWatchStateChange?()
        resend()
    }
    #else
    func sessionCompanionAppInstalledDidChange(_ session: WCSession) { resend() }
    #endif

    func session(_ session: WCSession, didReceiveApplicationContext ctx: [String: Any]) {
        if let data = ctx["state"] as? Data { onReceive?(data) }
    }

    // MARK: Starting on the watch (live messages; they need the other app running)
    // "start" asks the watch to run a day, "began" tells the phone it's under way.

    var onStartRequest: (@Sendable (String) -> Void)?
    var onRunBegan: (@Sendable () -> Void)?

    func sendMessage(_ kind: String, _ dayID: String) -> Bool {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              WCSession.default.isReachable else { return false }
        WCSession.default.sendMessage([kind: dayID], replyHandler: nil)
        return true
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        if let id = message["start"] as? String { onStartRequest?(id) }
        if message["began"] != nil { onRunBegan?() }
    }

    #if os(iOS)
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { WCSession.default.activate() }
    #endif
}
