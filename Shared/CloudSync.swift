import Foundation
import os

/// The part of NSUbiquitousKeyValueStore that CloudSync uses, so tests can stand in for it.
protocol KeyValueCloud: AnyObject {
    func data(forKey key: String) -> Data?
    func set(_ value: Any?, forKey key: String)
    @discardableResult func synchronize() -> Bool
}

extension NSUbiquitousKeyValueStore: KeyValueCloud {}

/// Keeps a copy of the synced state (runs, erased-run IDs, settings) in the user's own
/// iCloud key-value storage, so a new or reset iPhone gets its progress back. Only the
/// iPhone uses it: the watch keeps syncing through the iPhone.
///
/// The stored value is the same JSON the watch gets, and merging works the same way, so
/// copies from several iPhones combine rather than replace each other.
final class CloudSync: @unchecked Sendable {
    static let key = "state.v1"
    /// iCloud allows 1 MB per key; leave room.
    static let maxBytes = 900_000
    /// Device-only: whether this iPhone syncs with iCloud.
    static let enabledKey = "iCloudSyncEnabled"

    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    var onReceive: (@Sendable (Data) -> Void)?
    private let store: KeyValueCloud
    private let log = Logger(subsystem: "com.nktrox.c25k", category: "icloud")
    private var observer: NSObjectProtocol?

    init(store: KeyValueCloud = NSUbiquitousKeyValueStore.default) {
        self.store = store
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

    /// Delivers the copy in iCloud, if there is one.
    func fetch() {
        guard Self.isEnabled, let data = store.data(forKey: Self.key) else { return }
        onReceive?(data)
    }

    func push(_ data: Data) {
        guard Self.isEnabled else { return }
        guard data.count <= Self.maxBytes else {
            log.error("Not syncing to iCloud: \(data.count) bytes is over the limit")
            return
        }
        guard store.data(forKey: Self.key) != data else { return }
        store.set(data, forKey: Self.key)
    }

    private func changed(_ note: Notification) {
        let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            log.error("iCloud key-value storage is over quota")
            return
        }
        // A different iCloud account: its copy belongs to someone else's history as much as
        // ours, so don't fold it in. The next save writes ours there.
        if reason == NSUbiquitousKeyValueStoreAccountChange { return }
        fetch()
    }
}
