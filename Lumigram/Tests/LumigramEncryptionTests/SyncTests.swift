import Foundation
import XCTest
import LumigramBase
@testable import LumigramCore
@testable import LumigramEncryptionRules

/// Two or three devices of one user, each with its own copy of an entry, merging the others' copies.
final class EncryptionSyncTests: XCTestCase {
    private func key(_ fingerprint: String, _ id: Int32, date: Int32? = nil, publicKey: String? = nil) -> LumigramPeerKey.Key {
        return LumigramPeerKey.Key(fingerprint: fingerprint, publicKey: publicKey ?? fingerprint.lowercased(), messageId: id, date: date ?? id)
    }

    /// One user action on a device: the change is stamped the way the store stamps it.
    private func act(_ entry: inout LumigramPeerKey, at time: Double, _ f: (inout LumigramPeerKey) -> Void) {
        var after = entry
        f(&after)
        entry = LumigramEncryptionSync.stamp(before: entry, after: after, now: time)
    }

    /// Joins two copies of one key as sets of comma-separated parts, keeping the stored order first, like rPGP's
    /// merge keeps the stored packets first.
    private func mergeKeys(_ stored: String, _ incoming: String) -> String? {
        var parts = stored.split(separator: ",").map(String.init)
        for part in incoming.split(separator: ",").map(String.init) where !parts.contains(part) {
            parts.append(part)
        }
        return parts.joined(separator: ",")
    }

    private func merge(_ local: LumigramPeerKey, _ others: LumigramPeerKey...) -> LumigramPeerKey {
        return LumigramEncryptionSync.merge(local, others.map(LumigramEncryptionSync.shared), mergeKeys: self.mergeKeys)
    }

    private func known(_ fingerprint: String, _ id: Int32) -> LumigramPeerKey {
        var entry = LumigramPeerKey()
        entry.key = self.key(fingerprint, id)
        return entry
    }

    func testVerificationCountsForTheKeyItWasGivenTo() {
        var phone = self.known("A", 1)
        let pad = self.known("A", 1)
        self.act(&phone, at: 10) { $0.verified = true }
        XCTAssertEqual(phone.sync?.verified, "A")

        let padMerged = self.merge(pad, phone)
        XCTAssertTrue(padMerged.verified, "the phone compared the code for this very key")
        XCTAssertNil(padMerged.sync?.verified, "the pad doesn't claim the phone's comparison as its own")
        XCTAssertNil(LumigramEncryptionSync.shared(padMerged).sync?.verified)

        // The pad saw their key change before the phone did: the comparison was for the old key.
        var changed = pad
        let _ = LumigramEncryptionRules.receiveKey(&changed, fingerprint: "B", publicKey: "b", messageId: 2, date: 2, autoAccept: true)
        changed = LumigramEncryptionSync.stamp(before: pad, after: changed, now: 20)
        let phoneMerged = self.merge(phone, changed)
        XCTAssertEqual(phoneMerged.key?.fingerprint, "B")
        XCTAssertFalse(phoneMerged.verified, "a verification never moves to another key")
        XCTAssertFalse(self.merge(changed, phone).verified)
        XCTAssertEqual(phoneMerged.retiredKeys.map(\.fingerprint), ["A"])
    }

    func testTrustIsBoundToTheKeyToo() {
        var phone = self.known("A", 1)
        phone.strict = true
        self.act(&phone, at: 10) { LumigramEncryptionRules.trust(&$0) }
        var pad = self.known("A", 1)
        pad.strict = true
        XCTAssertTrue(self.merge(pad, phone).trusted)

        let _ = LumigramEncryptionRules.receiveKey(&pad, fingerprint: "B", publicKey: "b", messageId: 2, date: 2, autoAccept: true)
        let merged = self.merge(phone, pad)
        XCTAssertFalse(merged.trusted)
        XCTAssertEqual(LumigramEncryptionRules.chatState(merged, own: .usable), .off)
        var on = merged
        on.enabled = true
        XCTAssertEqual(LumigramEncryptionRules.chatState(on, own: .usable), .paused, "strict waits for trust in the new key")
    }

    func testAKeyKeptOutStaysOutUnlessLetInLater() {
        var phone = self.known("A", 1)
        let _ = LumigramEncryptionRules.receiveKey(&phone, fingerprint: "B", publicKey: "b", messageId: 2, date: 2, autoAccept: true)
        let pad = phone
        self.act(&phone, at: 10) { LumigramEncryptionRules.keepPreviousKey(&$0) }

        let padMerged = self.merge(pad, phone)
        XCTAssertEqual(padMerged.key?.fingerprint, "A", "Keep Previous Key on the phone holds on the pad")
        XCTAssertEqual(padMerged.rejected, ["B"])
        XCTAssertNil(padMerged.replaced)
        XCTAssertFalse(padMerged.retiredKeys.contains { $0.fingerprint == "A" || $0.fingerprint == "B" })

        // The same moment on both: kept out wins.
        var tie = pad
        tie.sync = LumigramPeerSync(times: ["accepted:B": 10])
        XCTAssertTrue(self.merge(tie, phone).rejected.contains("B"))

        // Forgotten on the phone, then taken in again on purpose on the pad (Use New Key): that holds on the phone.
        self.act(&phone, at: 20) { LumigramEncryptionRules.forget(&$0) }
        var later = self.merge(padMerged, phone)
        XCTAssertNil(later.key)
        let _ = LumigramEncryptionRules.receiveKey(&later, fingerprint: "B", publicKey: "b", messageId: 3, date: 3)
        XCTAssertEqual(later.pending?.fingerprint, "B")
        self.act(&later, at: 30) { LumigramEncryptionRules.useNewKey(&$0) }
        let phoneMerged = self.merge(phone, later)
        XCTAssertEqual(phoneMerged.key?.fingerprint, "B")
        XCTAssertEqual(phoneMerged.rejected, ["A"])
        XCTAssertTrue(phoneMerged.trusted, "Use New Key trusts the key on the device it was chosen on")
    }

    func testForgetOnOneDeviceForgetsEverywhere() {
        var phone = self.known("A", 1)
        LumigramEncryptionRules.turnOn(&phone, ownFingerprint: "OWN")
        phone.verified = true
        let pad = phone
        self.act(&phone, at: 10) { LumigramEncryptionRules.forget(&$0) }

        let merged = self.merge(pad, phone)
        XCTAssertNil(merged.key)
        XCTAssertFalse(merged.enabled)
        XCTAssertFalse(merged.verified)
        XCTAssertEqual(merged.rejected, ["A"])
        XCTAssertTrue(merged.retiredKeys.isEmpty, "forgotten keys don't sign their messages any more")
        XCTAssertFalse(LumigramEncryptionRules.isEncrypted(merged))
    }

    func testOnOffChoicesGoToTheLaterOneOrTheSaferOne() {
        var phone = self.known("A", 1)
        var pad = phone
        self.act(&phone, at: 10) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN", strict: true) }
        XCTAssertTrue(self.merge(pad, phone).enabled)
        XCTAssertTrue(self.merge(pad, phone).strict)
        XCTAssertEqual(self.merge(pad, phone).sentOwnKey, "OWN")

        self.act(&pad, at: 20) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN", strict: true) }
        self.act(&pad, at: 30) { LumigramEncryptionRules.turnOff(&$0) }
        self.act(&pad, at: 31) { $0.strict = false }
        let merged = self.merge(phone, pad)
        XCTAssertFalse(merged.enabled, "turned off later on the pad")
        XCTAssertFalse(merged.strict)

        // Entries from before syncing have no times: the safer choice wins.
        var old = self.known("A", 1)
        old.enabled = true
        old.strict = true
        XCTAssertTrue(self.merge(self.known("A", 1), old).enabled)
        XCTAssertTrue(self.merge(self.known("A", 1), old).strict)
        XCTAssertTrue(self.merge(old, self.known("A", 1)).enabled)
    }

    func testMarksFromBeforeSyncingAreTheDevicesOwn() {
        var old = self.known("A", 1)
        old.verified = true
        old.rejected = ["X"]
        let merged = self.merge(self.known("A", 1), old)
        XCTAssertTrue(merged.verified)
        XCTAssertEqual(merged.rejected, ["X"])
        XCTAssertEqual(LumigramEncryptionSync.shared(old).sync?.verified, "A")
    }

    func testANewerKeyFromAnotherDeviceTakesOverOrWaits() {
        var phone = self.known("A", 1)
        phone.strict = true
        let _ = LumigramEncryptionRules.receiveKey(&phone, fingerprint: "B", publicKey: "b", messageId: 2, date: 2, autoAccept: false)
        XCTAssertEqual(phone.pending?.fingerprint, "B")
        let pad = self.known("A", 1)
        let padMerged = self.merge(pad, phone)
        XCTAssertEqual(padMerged.key?.fingerprint, "A")
        XCTAssertEqual(padMerged.pending?.fingerprint, "B", "still waiting for the user, on every device")

        // A key the other device has as its current one, newer than ours, is theirs now; ours is earlier.
        var mac = self.known("A", 1)
        let _ = LumigramEncryptionRules.receiveKey(&mac, fingerprint: "B", publicKey: "b", messageId: 2, date: 2, vouchedByCurrent: true)
        let merged = self.merge(pad, mac)
        XCTAssertEqual(merged.key?.fingerprint, "B")
        XCTAssertEqual(merged.vouchedFrom, "A")
        XCTAssertEqual(LumigramEncryptionRules.signerKey(merged, fingerprint: "A", strict: false), .theirs)
    }

    func testCopiesOfOneKeyAreJoinedSoNothingEitherHasIsLost() {
        var phone = LumigramPeerKey()
        phone.key = self.key("A", 1, publicKey: "a,pq")
        var pad = LumigramPeerKey()
        pad.key = self.key("A", 1, publicKey: "a,revoked")
        let merged = self.merge(phone, pad)
        XCTAssertEqual(merged.key?.publicKey, "a,pq,revoked")
    }

    func testDevicesSettleOnOneStateAndStopWriting() {
        var phone = self.known("A", 1)
        phone.key?.publicKey = "a,pq"
        self.act(&phone, at: 10) { $0.verified = true }
        var pad = self.known("A", 1)
        pad.key?.publicKey = "a,revoked"
        let _ = LumigramEncryptionRules.receiveKey(&pad, fingerprint: "B", publicKey: "b", messageId: 2, date: 2, autoAccept: true)
        var mac = self.known("C", 3)
        self.act(&mac, at: 5) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN", strict: false) }
        self.act(&mac, at: 6) { $0.rejected.append("C") }

        var devices = [phone, pad, mac]
        var rounds = 0
        while true {
            var next = devices
            for index in devices.indices {
                next[index] = LumigramEncryptionSync.merge(devices[index], devices.indices.filter { $0 != index }.map { LumigramEncryptionSync.shared(devices[$0]) }, mergeKeys: self.mergeKeys)
            }
            if next == devices {
                break
            }
            devices = next
            rounds += 1
            XCTAssertLessThan(rounds, 4, "devices keep rewriting each other")
            if rounds >= 4 {
                return
            }
        }
        for device in devices {
            XCTAssertEqual(device.key?.fingerprint, "B")
            XCTAssertFalse(device.verified)
            XCTAssertTrue(device.enabled)
            XCTAssertEqual(device.rejected, ["C"])
            XCTAssertEqual(Set(device.retiredKeys.map(\.fingerprint)), ["A"])
            XCTAssertEqual(Set(device.retiredKeys.first?.publicKey.split(separator: ",") ?? []), ["a", "pq", "revoked"])
        }
    }

    func testWhatDescribesOneDeviceStaysThere() {
        var local = LumigramPeerKey()
        local.lost = true
        local.readers = [1, 2]
        var other = self.known("A", 1)
        other.readers = [3]
        other.lost = true
        let shared = LumigramEncryptionSync.shared(other)
        XCTAssertFalse(shared.lost)
        XCTAssertNil(shared.readers)
        let merged = LumigramEncryptionSync.merge(local, [shared], mergeKeys: self.mergeKeys)
        XCTAssertFalse(merged.lost, "another device's copy brings the chat's keys back")
        XCTAssertEqual(merged.readers, [1, 2])
        XCTAssertEqual(merged.key?.fingerprint, "A")
    }

    func testTheStoreStampsChangesAndMergesOtherDevices() {
        let account: Int64 = 7_000_002
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumigram-sync-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            LumigramEncryptedChats.set([], account: account)
            LumigramEncryptionStore.published = nil
        }
        var published: [Int64] = []
        LumigramEncryptionStore.published = { _, peer, _ in published.append(peer) }
        let store = LumigramEncryptionStore(account: account, url: directory.appendingPathComponent("\(account).json"))
        store.update(1) { $0.key = self.key("A", 1) }
        let entry = store.update(1) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN") }
        XCTAssertNotNil(entry.sync?.times["enabled"])
        XCTAssertEqual(published, [1, 1])
        store.update(1) { _ in }
        XCTAssertEqual(published, [1, 1], "nothing changed, nothing sent")

        var other = self.known("B", 1)
        LumigramEncryptionRules.turnOn(&other, ownFingerprint: "OWN")
        XCTAssertEqual(store.merge([2: [LumigramEncryptionSync.shared(other)]], mergeKeys: self.mergeKeys), [2])
        XCTAssertEqual(LumigramEncryptedChats.peers(account: account), [1, 2], "a chat turned on elsewhere is encrypted here")
        XCTAssertEqual(published, [1, 1, 2])
        XCTAssertEqual(store.merge([2: [LumigramEncryptionSync.shared(other)]], mergeKeys: self.mergeKeys), [], "merging again changes nothing")
        XCTAssertEqual(LumigramEncryptionStore(account: account, url: directory.appendingPathComponent("\(account).json")).peer(2).key?.fingerprint, "B")
    }
}

final class SettingsSyncTests: XCTestCase {
    func testTheLaterChoiceWins() {
        let names: Set<String> = ["a", "b", "c", "d", "e"]
        let (take, send) = LumigramSettingsSync.reconcile(local: ["a": 10, "b": 30, "d": 5, "x": 99], remote: ["a": 20, "b": 20, "c": 1, "d": 5, "y": 99], names: names)
        XCTAssertEqual(take, ["a", "c"])
        XCTAssertEqual(send, ["b"])
    }

    /// A shared copy in memory, like iCloud key-value storage or the Keychain items of all devices.
    private final class Copy {
        var values: [String: (value: Any, time: Double)] = [:]

        var remote: LumigramSettingsSync.Remote {
            return LumigramSettingsSync.Remote(read: { self.values }, write: { name, value, time in self.values[name] = (value, time) })
        }
    }

    private var suites: [String] = []

    override func tearDown() {
        for suite in self.suites {
            UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite)
        }
    }

    private func device(_ iCloud: Copy, _ keychain: Copy, before: (LumigramSettings) -> Void = { _ in }) -> (LumigramSettings, LumigramSettingsSync) {
        let suite = "lumigram-settings-\(UUID().uuidString)"
        self.suites.append(suite)
        let defaults = UserDefaults(suiteName: suite)!
        let settings = LumigramSettings(defaults: defaults)
        before(settings)
        let sync = LumigramSettingsSync(settings: settings, defaults: defaults)
        sync.start(remotes: [.iCloud: iCloud.remote, .keychain: keychain.remote])
        return (settings, sync)
    }

    func testDevicesFollowTheLaterChoice() {
        let iCloud = Copy()
        let keychain = Copy()
        let (phone, phoneSync) = self.device(iCloud, keychain)
        let (pad, padSync) = self.device(iCloud, keychain)
        phone[.hideReactions] = true
        phone[.speedBoost] = LumigramSpeedBoost.maximum.rawValue
        padSync.pull()
        XCTAssertTrue(pad[.hideReactions])
        XCTAssertEqual(pad[.speedBoost], LumigramSpeedBoost.maximum.rawValue)

        Thread.sleep(forTimeInterval: 0.01)
        pad[.hideReactions] = false
        phoneSync.pull()
        XCTAssertFalse(phone[.hideReactions])

        phone[.sendWithReturn] = true
        padSync.pull()
        XCTAssertFalse(pad[.sendWithReturn], "stays on its device")
        XCTAssertNil(iCloud.values[LumigramSettings.Keys.sendWithReturn.name])

        // What decides encryption goes only through the Keychain, and a value planted in key-value storage is ignored.
        phone[.encryptionStrictDefault] = true
        XCTAssertNil(iCloud.values[LumigramSettings.Keys.encryptionStrictDefault.name])
        padSync.pull()
        XCTAssertTrue(pad[.encryptionStrictDefault])
        iCloud.values[LumigramSettings.Keys.encryptionStrictDefault.name] = (false, Date().timeIntervalSince1970 + 1000)
        iCloud.values[LumigramSettings.Keys.encryptionKeySync.name] = (false, Date().timeIntervalSince1970 + 1000)
        padSync.pull()
        XCTAssertTrue(pad[.encryptionStrictDefault])
        XCTAssertTrue(pad[.encryptionKeySync])

        // With Sync Settings off, nothing comes or goes.
        pad[.settingsSync] = false
        Thread.sleep(forTimeInterval: 0.01)
        phone[.hideReactions] = true
        padSync.pull()
        XCTAssertFalse(pad[.hideReactions])
        pad[.settingsSync] = true
        XCTAssertTrue(pad[.hideReactions], "turning it on takes in the later choices")
    }

    func testChoicesFromBeforeSyncingFillGapsButOverruleNothing() {
        let iCloud = Copy()
        let keychain = Copy()
        let (_, _) = self.device(iCloud, keychain) { $0[.hideStories] = true }
        let (fresh, _) = self.device(iCloud, keychain)
        XCTAssertTrue(fresh[.hideStories])
        let (other, _) = self.device(iCloud, keychain) { $0[.hideStories] = false }
        XCTAssertFalse(other[.hideStories], "two old choices: each device keeps its own until the next one")
    }

    func testOnlyListedSettingsSyncAndEncryptionOnesStayOffKeyValueStorage() {
        let sync = LumigramSettings.sync
        XCTAssertEqual(sync[LumigramSettings.Keys.hideReactions.name], .iCloud)
        XCTAssertEqual(sync[LumigramSettings.Keys.speedBoost.name], .iCloud)
        XCTAssertEqual(sync[LumigramSettings.Keys.encryptionStrictDefault.name], .keychain)
        XCTAssertEqual(sync[LumigramSettings.Keys.encryptedNotificationText.name], .keychain)
        for key in [LumigramSettings.Keys.settingsSync, .encryptionKeySync, .encryptedSearch, .sendWithReturn] as [LumigramSettings.Key<Bool>] {
            XCTAssertNil(sync[key.name], key.name)
        }
        XCTAssertNil(sync[LumigramDefaults.key("encryptedChats")])
    }
}
