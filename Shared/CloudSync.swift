import Foundation
import os

/// The part of NSUbiquitousKeyValueStore that CloudSync uses, so tests can stand in for it.
protocol KeyValueCloud: AnyObject {
    var dictionaryRepresentation: [String: Any] { get }
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    func removeObject(forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: KeyValueCloud {}

/// Keeps a copy of the synced state in the user's own iCloud key-value storage, so a new
/// or reset iPhone gets its progress back. Only the iPhone uses it: the watch keeps
/// syncing through the iPhone.
///
/// Each run is its own key ("r.<id>"), and so is each erased run ("d.<id>", which replaces
/// the run's key). iCloud settles clashes per key, newest write wins, so with one key per
/// run a device only ever adds what it has: a fresh install, or one whose copy of iCloud
/// hasn't downloaded yet, can't overwrite runs it hasn't seen. Settings are one key per
/// device ("s.<device>"), written only once changed there, and the newest change wins.
final class CloudSync: @unchecked Sendable {
    static let settingsPrefix = "s."
    static let runPrefix = "r."
    static let erasedPrefix = "d."
    /// iCloud allows 1024 keys; keep a margin.
    static let maxKeys = 1000
    /// Device-only: whether this iPhone syncs with iCloud.
    static let enabledKey = "iCloudSyncEnabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Called with an encoded SyncState built from what iCloud has.
    var onReceive: (@Sendable (Data) -> Void)?
    private let store: KeyValueCloud
    private let settingsKey: String
    private let log = Logger(subsystem: "com.nktrox.c25k", category: "icloud")
    private var observer: NSObjectProtocol?

    init(store: KeyValueCloud = NSUbiquitousKeyValueStore.default, deviceID: String = CloudSync.deviceID) {
        self.store = store
        settingsKey = Self.settingsPrefix + deviceID
    }

    /// A random ID for this install, naming its settings key.
    static var deviceID: String {
        if let id = UserDefaults.standard.string(forKey: "iCloudDeviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "iCloudDeviceID")
        return id
    }

    /// Starts listening, and hands over whatever iCloud already has.
    func start() {
        guard Self.isEnabled else { return }
        if observer == nil, let kvs = store as? NSUbiquitousKeyValueStore {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: kvs, queue: nil
            ) { [weak self] note in self?.changed(note) }
        }
        store.synchronize()
        fetch()
    }

    func stop() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
    }

    /// What iCloud has, as a SyncState; nil if it has nothing of ours.
    func cloudState() -> SyncState? {
        let all = store.dictionaryRepresentation
        var state = SyncState()
        let decoder = JSONDecoder()
        for (key, value) in all {
            if key.hasPrefix(Self.erasedPrefix), let id = UUID(uuidString: String(key.dropFirst(Self.erasedPrefix.count))) {
                state.deletedRecordIDs.insert(id)
            } else if key.hasPrefix(Self.runPrefix), let data = value as? Data,
                      let record = try? decoder.decode(RunRecord.self, from: data) {
                state.records.append(record)
            }
        }
        state.eraseDeleted()
        let settings = all.filter { $0.key.hasPrefix(Self.settingsPrefix) }
            .compactMap { ($0.value as? Data).flatMap { try? decoder.decode(Settings.self, from: $0) } }
        if let newest = settings.max(by: { $0.modifiedAt < $1.modifiedAt }) { state.settings = newest }
        let any = !state.records.isEmpty || !state.deletedRecordIDs.isEmpty || !settings.isEmpty
        return any ? state : nil
    }

    /// Delivers what iCloud has, if anything.
    func fetch() {
        guard Self.isEnabled, let state = cloudState(), let data = try? JSONEncoder().encode(state) else { return }
        onReceive?(data)
    }

    /// Adds whatever iCloud lacks from this encoded SyncState. Never removes a run unless
    /// it's been erased.
    func push(_ data: Data) {
        guard Self.isEnabled, let local = try? JSONDecoder().decode(SyncState.self, from: data) else { return }
        let all = store.dictionaryRepresentation
        var keys = all.count
        let encoder = JSONEncoder()

        for id in local.deletedRecordIDs {
            let erased = Self.erasedPrefix + id.uuidString
            if all[erased] == nil {
                store.set(true, forKey: erased)
                keys += 1
            }
            let run = Self.runPrefix + id.uuidString
            if all[run] != nil {
                store.removeObject(forKey: run)
                keys -= 1
            }
        }
        for record in local.records {
            let key = Self.runPrefix + record.id.uuidString
            guard all[key] == nil, all[Self.erasedPrefix + record.id.uuidString] == nil else { continue }
            guard keys < Self.maxKeys else {
                log.error("Not syncing more runs to iCloud: \(keys) keys is at the limit")
                break
            }
            if let value = try? encoder.encode(record) {
                store.set(value, forKey: key)
                keys += 1
            }
        }
        // Defaults never changed here (a fresh install) aren't written: there's nothing to
        // share, and other devices' choices stay. Each device writes only its own key.
        if local.settings.modifiedAt > .distantPast, keys < Self.maxKeys || all[settingsKey] != nil,
           let value = try? encoder.encode(local.settings), all[settingsKey] as? Data != value {
            store.set(value, forKey: settingsKey)
        }
    }

    private func changed(_ note: Notification) {
        let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            log.error("iCloud key-value storage is over quota")
            return
        }
        // A different iCloud account holds someone else's runs: don't fold them in here.
        // Ours are added there with the next save.
        if reason == NSUbiquitousKeyValueStoreAccountChange { return }
        fetch()
    }
}
