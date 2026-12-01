import Foundation

/// What only this device can say about an entry, kept with it and synced along with it.
public struct LumigramPeerSync: Codable, Equatable {
    /// The key this device verified (compared the safety code) or trusted itself. Another device's mark counts only
    /// for the key it was given to, and a mark taken over from another device isn't passed on as this device's own.
    public var verified: String?
    public var trusted: String?
    /// When each synced choice was last made, here or on another device (seconds since 1970): "enabled", "strict",
    /// "sentOwnKey", and "rejected:<fingerprint>" or "accepted:<fingerprint>" for keeping a key out or letting it in.
    public var times: [String: Double]

    public init(verified: String? = nil, trusted: String? = nil, times: [String: Double] = [:]) {
        self.verified = verified
        self.trusted = trusted
        self.times = times
    }
}

/// One synced item as the Keychain holds it: its name, its data, and the time of the reset it was written after.
public struct LumigramSyncItem {
    public let name: String
    public let data: Data
    public let generation: Double

    public init(name: String, data: Data, generation: Double) {
        self.name = name
        self.data = data
        self.generation = generation
    }
}

/// How the encryption state of the user's devices (one Apple ID) becomes one. Each device keeps its own copy of every
/// entry in iCloud Keychain, which is end-to-end encrypted, and merges the others' into its own. A conflict never
/// makes a chat less safe: a key kept out stays out unless it was let in later, a mark of trust or verification counts
/// only for the key it was given to, and on/off choices go to the later one, or to the safer one at the same moment.
public enum LumigramEncryptionSync {
    /// A change made on this device, with what it decided recorded for the others.
    public static func stamp(before: LumigramPeerKey, after: LumigramPeerKey, now: Double) -> LumigramPeerKey {
        var after = after
        var sync = self.own(before)
        if after.enabled != before.enabled {
            sync.times["enabled"] = now
        }
        if after.strict != before.strict {
            sync.times["strict"] = now
        }
        if after.sentOwnKey != before.sentOwnKey {
            sync.times["sentOwnKey"] = now
        }
        for fingerprint in after.rejected where !before.rejected.contains(fingerprint) {
            sync.times["rejected:" + fingerprint] = now
        }
        for fingerprint in before.rejected where !after.rejected.contains(fingerprint) {
            sync.times["accepted:" + fingerprint] = now
        }
        let keyChanged = after.key?.fingerprint != before.key?.fingerprint
        if keyChanged || after.verified != before.verified {
            sync.verified = after.verified ? after.key?.fingerprint : nil
        }
        if keyChanged || after.trusted != before.trusted {
            sync.trusted = after.trusted ? after.key?.fingerprint : nil
        }
        after.sync = sync
        return after
    }

    /// The entry as another device gets it: without what describes this device only.
    public static func shared(_ entry: LumigramPeerKey) -> LumigramPeerKey {
        var entry = entry
        entry.sync = self.own(entry)
        entry.lost = false
        entry.readers = nil
        entry.leftOut = nil
        return entry
    }

    /// This device's entry with the other devices' copies merged in. `mergeKeys` joins two copies of one public key
    /// (`LumigramPGP.mergePublic`), so a revocation or a subkey either has stays.
    public static func merge(_ local: LumigramPeerKey, _ others: [LumigramPeerKey], mergeKeys: (String, String) -> String?) -> LumigramPeerKey {
        let mine = self.own(local)
        let all = [local] + others
        let time = { (entry: LumigramPeerKey, name: String) -> Double in entry.sync?.times[name] ?? 0.0 }

        var times = mine.times
        for entry in others {
            for (name, value) in entry.sync?.times ?? [:] where value > times[name] ?? -.infinity {
                times[name] = value
            }
        }

        // Kept out unless let in later; at the same moment, kept out.
        var rejected: [String] = []
        for fingerprint in all.flatMap(\.rejected) where !rejected.contains(fingerprint) {
            if (times["accepted:" + fingerprint] ?? -.infinity) <= (times["rejected:" + fingerprint] ?? 0.0) {
                rejected.append(fingerprint)
            }
        }
        let usable = { (key: LumigramPeerKey.Key) -> Bool in !rejected.contains(key.fingerprint) }

        // Every copy of a key, this device's first, joined into one.
        var copies: [String: LumigramPeerKey.Key] = [:]
        var order: [String] = []
        for key in all.flatMap({ [$0.key, $0.pending, $0.replaced].compactMap { $0 } + $0.retiredKeys }) {
            guard let stored = copies[key.fingerprint] else {
                copies[key.fingerprint] = key
                order.append(key.fingerprint)
                continue
            }
            var joined = self.isNewer(key, than: stored) ? key : stored
            joined.publicKey = stored.publicKey == key.publicKey ? stored.publicKey : mergeKeys(stored.publicKey, key.publicKey) ?? stored.publicKey
            copies[key.fingerprint] = joined
        }
        let newest = { (keys: [LumigramPeerKey.Key]) -> LumigramPeerKey.Key? in
            return keys.reduce(nil) { best, key in best.map { self.isNewer(key, than: $0) ? key : $0 } ?? key }
        }

        var merged = LumigramPeerKey()
        merged.rejected = rejected
        merged.key = newest(all.compactMap(\.key).filter(usable)).flatMap { copies[$0.fingerprint] }
        let current = merged.key?.fingerprint
        let retired = order.filter { fingerprint in
            fingerprint != current && !rejected.contains(fingerprint) && all.contains { entry in
                entry.retiredKeys.contains { $0.fingerprint == fingerprint } || entry.key?.fingerprint == fingerprint
            }
        }
        merged.retiredKeys = retired.compactMap { copies[$0] }
        merged.pending = newest(all.compactMap(\.pending).filter { pending in
            usable(pending) && pending.fingerprint != current && !retired.contains(pending.fingerprint) && merged.key.map { self.isNewer(pending, than: $0) } ?? true
        }).flatMap { copies[$0.fingerprint] }

        let withCurrent = all.filter { current != nil && $0.key?.fingerprint == current }
        let claims = [mine] + others.map(self.own)
        merged.verified = current != nil && (claims.contains { $0.verified == current } || (local.verified && local.key?.fingerprint == current))
        merged.trusted = current != nil && (claims.contains { $0.trusted == current } || (local.trusted && local.key?.fingerprint == current))
        if !merged.verified && !merged.trusted {
            merged.replaced = withCurrent.compactMap(\.replaced).first { usable($0) && $0.fingerprint != current }.flatMap { copies[$0.fingerprint] }
        }
        merged.vouchedFrom = withCurrent.first?.vouchedFrom

        let latest = { (name: String) -> [LumigramPeerKey] in
            let best = all.map { time($0, name) }.max() ?? 0.0
            return all.filter { time($0, name) == best }
        }
        merged.enabled = latest("enabled").contains { $0.enabled }
        merged.strict = latest("strict").contains { $0.strict }
        merged.sentOwnKey = latest("sentOwnKey").compactMap(\.sentOwnKey).max()
        merged.isGroup = all.contains { $0.isGroup }

        merged.lost = local.lost && others.isEmpty
        merged.readers = local.readers
        merged.leftOut = local.leftOut
        merged.sync = LumigramPeerSync(verified: mine.verified, trusted: mine.trusted, times: times)
        return merged
    }

    /// What of an entry outlives a reset made at `time` on one of the user's devices: the choices made after it, with
    /// the keys the chat had when they were made; nil when every choice came before it. Trust and verification don't
    /// carry a time, so they go and are earned again.
    public static func afterReset(_ entry: LumigramPeerKey, at time: Double) -> LumigramPeerKey? {
        let times = (entry.sync?.times ?? [:]).filter { $0.value >= time }
        guard !times.isEmpty else {
            return nil
        }
        var kept = entry
        if times["enabled"] == nil {
            kept.enabled = false
        }
        if times["strict"] == nil {
            kept.strict = false
        }
        if times["sentOwnKey"] == nil {
            kept.sentOwnKey = nil
        }
        kept.rejected = entry.rejected.filter { times["rejected:" + $0] != nil }
        kept.verified = false
        kept.trusted = false
        kept.sync = LumigramPeerSync(times: times)
        return kept
    }

    /// The name of the item holding the time of the last Reset Encryption on any of the user's devices.
    public static let resetItem = "reset"

    /// The time of a reset in `items` this device hasn't taken part in yet (`generation`: the last one it did).
    public static func reset(in items: [LumigramSyncItem], after generation: Double) -> Double? {
        let time = items.first { $0.name == self.resetItem }.flatMap { Double(String(decoding: $0.data, as: UTF8.self)) }
        return time.flatMap { $0 > generation ? $0 : nil }
    }

    /// An account's copies in `items` written since the last reset this device took part in (`generation`), by peer:
    /// this device's own (`device`) and the others'.
    public static func copies(in items: [LumigramSyncItem], account: Int64, device: String, generation: Double) -> (mine: [Int64: LumigramPeerKey], others: [Int64: [LumigramPeerKey]]) {
        let decoder = JSONDecoder()
        var mine: [Int64: LumigramPeerKey] = [:]
        var others: [Int64: [LumigramPeerKey]] = [:]
        for item in items where item.generation >= generation {
            let parts = item.name.split(separator: ":")
            guard parts.count == 3, Int64(parts[0]) == account, let peer = Int64(parts[1]), let entry = try? decoder.decode(LumigramPeerKey.self, from: item.data) else {
                continue
            }
            if parts[2] == device {
                mine[peer] = entry
            } else {
                others[peer, default: []].append(entry)
            }
        }
        return (mine, others)
    }

    /// Which of two copies came later: by the message's date, then by id within one id space.
    static func isNewer(_ key: LumigramPeerKey.Key, than other: LumigramPeerKey.Key) -> Bool {
        if let date = key.date, let otherDate = other.date, date != otherDate {
            return date > otherDate
        }
        if (key.space ?? 0) == (other.space ?? 0), let id = key.messageId, let otherId = other.messageId, id != otherId {
            return id > otherId
        }
        return (key.date ?? 0, key.messageId ?? 0, key.fingerprint) > (other.date ?? 0, other.messageId ?? 0, other.fingerprint)
    }

    /// What this device itself decided; entries from before syncing count their marks as this device's.
    private static func own(_ entry: LumigramPeerKey) -> LumigramPeerSync {
        if let sync = entry.sync {
            return sync
        }
        return LumigramPeerSync(verified: entry.verified ? entry.key?.fingerprint : nil, trusted: entry.trusted ? entry.key?.fingerprint : nil)
    }
}
