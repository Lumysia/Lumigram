import Foundation
import LumigramBase

/// Keeps Lumigram's settings the same on the user's devices that share an Apple ID. Each setting travels as its value
/// and when it was chosen, and the later choice wins. Most go through iCloud key-value storage; the ones that decide
/// what encryption trusts go through iCloud Keychain, which is end-to-end encrypted (`LumigramSettings.sync`).
public final class LumigramSettingsSync {
    /// A synced copy of settings: by name, the value and when it was chosen (seconds since 1970).
    public struct Remote {
        public let read: () -> [String: (value: Any, time: Double)]
        public let write: (String, Any, Double) -> Void

        public init(read: @escaping () -> [String: (value: Any, time: Double)], write: @escaping (String, Any, Double) -> Void) {
            self.read = read
            self.write = write
        }
    }

    /// Posted on the main queue after settings chosen on another device were applied here; `userInfo["names"]` lists
    /// them.
    public static let applied = Notification.Name("LumigramSettingsSyncApplied")

    public static let shared = LumigramSettingsSync(settings: .shared, defaults: LumigramDefaults.store)

    private let settings: LumigramSettings
    private let defaults: UserDefaults
    private let lock = NSLock()
    private var remotes: [LumigramSettings.Sync: Remote] = [:]
    private static let timesKey = LumigramDefaults.key("settingTimes")

    init(settings: LumigramSettings, defaults: UserDefaults) {
        self.settings = settings
        self.defaults = defaults
    }

    /// For each setting, whichever side chose it later: names to take from the synced copy, and names to send to it.
    /// `local` holds when this device's values were chosen (a value never chosen here has no time and loses).
    public static func reconcile(local: [String: Double], remote: [String: Double], names: Set<String>) -> (take: [String], send: [String]) {
        var take: [String] = []
        var send: [String] = []
        for name in names.sorted() {
            let here = local[name]
            let there = remote[name]
            if let there, there > (here ?? -.infinity) {
                take.append(name)
            } else if let here, here > (there ?? -.infinity) {
                send.append(name)
            }
        }
        return (take, send)
    }

    /// A stable id for this install, naming what it writes to shared stores.
    public static var deviceId: String {
        let key = LumigramDefaults.key("deviceId")
        if let id = LumigramDefaults.store.string(forKey: key) {
            return id
        }
        let id = UUID().uuidString
        LumigramDefaults.store.set(id, forKey: key)
        return id
    }

    private var times: [String: Double] {
        get { self.defaults.dictionary(forKey: Self.timesKey) as? [String: Double] ?? [:] }
        set { self.defaults.set(newValue, forKey: Self.timesKey) }
    }

    /// Starts syncing through these copies, in the app only (extensions just read the settings).
    public func start(remotes: [LumigramSettings.Sync: Remote]) {
        self.lock.lock()
        self.remotes = remotes
        // Values chosen before settings synced count as chosen at the start of time: they fill in what another
        // device doesn't have, and never undo its choices.
        var times = self.times
        for name in LumigramSettings.sync.keys where times[name] == nil && self.settings.value(name) != nil {
            times[name] = 0.0
        }
        self.times = times
        self.lock.unlock()
        self.settings.chosen = { [weak self] name, value in
            self?.chosen(name, value: value)
        }
        self.pull()
    }

    /// Brings this device and the synced copies to the later choice of every setting, for the routes given (all by
    /// default): on start, when a copy changed elsewhere, and when sync is turned on.
    public func pull(_ routes: [LumigramSettings.Sync]? = nil) {
        guard self.settings[.settingsSync] else {
            return
        }
        var applied: [String] = []
        self.lock.lock()
        for (route, remote) in self.remotes where routes?.contains(route) ?? true {
            let names = Set(LumigramSettings.sync.filter { $0.value == route }.keys)
            let values = remote.read().filter { names.contains($0.key) }
            var times = self.times
            let (take, send) = Self.reconcile(local: times, remote: values.mapValues(\.time), names: names)
            for name in take {
                guard let value = values[name] else {
                    continue
                }
                self.settings.apply(name, value: value.value)
                times[name] = value.time
            }
            self.times = times
            for name in send {
                if let value = self.settings.value(name), let time = times[name] {
                    remote.write(name, value, time)
                }
            }
            applied += take
        }
        self.lock.unlock()
        if !applied.isEmpty {
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: Self.applied, object: nil, userInfo: ["names": applied])
            }
        }
    }

    private func chosen(_ name: String, value: Any) {
        let time = Date().timeIntervalSince1970
        self.lock.lock()
        self.times[name] = time
        let remote = LumigramSettings.sync[name].flatMap { self.remotes[$0] }
        self.lock.unlock()
        if name == LumigramSettings.Keys.settingsSync.name {
            self.pull()
        } else if self.settings[.settingsSync] {
            remote?.write(name, value, time)
        }
    }
}

#if os(iOS)
public extension LumigramSettingsSync.Remote {
    /// iCloud key-value storage: each setting as `{v, t}` under its own name.
    static func iCloud(changed: @escaping () -> Void) -> LumigramSettingsSync.Remote {
        let store = NSUbiquitousKeyValueStore.default
        let _ = NotificationCenter.default.addObserver(forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: nil) { _ in
            changed()
        }
        store.synchronize()
        return LumigramSettingsSync.Remote(read: {
            var values: [String: (value: Any, time: Double)] = [:]
            for (name, item) in store.dictionaryRepresentation {
                if let item = item as? [String: Any], let value = item["v"], let time = item["t"] as? Double {
                    values[name] = (value, time)
                }
            }
            return values
        }, write: { name, value, time in
            store.set(["v": value, "t": time], forKey: name)
        })
    }
}
#endif
