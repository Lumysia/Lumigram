import Foundation
import XCTest
import LumigramBase
@testable import LumigramCore
@testable import LumigramEncryptionRules

/// The user's devices syncing through a stand-in for iCloud Keychain, which reaches each device late, and Reset
/// Encryption on one of them. Each device runs what `LumigramSyncKeychain.pull` runs, on its own contacts file.
final class SyncResetTests: XCTestCase {
    private let account: Int64 = 7_000_003
    private let chat: Int64 = 42

    /// iCloud Keychain: what every device wrote, and what each device has received of it so far.
    private final class Cloud {
        var items: [String: LumigramSyncItem] = [:]
    }

    private final class Device {
        let name: String
        let id = UUID().uuidString
        let file: URL
        let account: Int64
        var store: LumigramEncryptionStore
        /// The last reset this device took part in (`LumigramSyncKeychain`'s generation).
        var generation = 0.0
        /// This device's view of the Keychain, which lags behind the cloud until `receive`.
        var view: [String: LumigramSyncItem] = [:]

        init(_ name: String, account: Int64, directory: URL) {
            self.name = name
            self.account = account
            self.file = directory.appendingPathComponent("\(name)-\(account).json")
            self.store = LumigramEncryptionStore(account: account, url: self.file)
        }

        /// The app was closed and opened again: the store is read back from its file.
        func relaunch() {
            self.store = LumigramEncryptionStore(account: self.account, url: self.file)
        }
    }

    private var directory: URL!
    private let cloud = Cloud()
    private var current: Device?

    override func setUp() {
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumigram-reset-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        LumigramEncryptionStore.published = { [unowned self] _, peer, entry in
            if let device = self.current {
                self.write(device, peer: peer, entry: entry)
            }
        }
    }

    override func tearDown() {
        LumigramEncryptionStore.published = nil
        LumigramEncryptedChats.set([], account: self.account)
        try? FileManager.default.removeItem(at: self.directory)
    }

    private func device(_ name: String) -> Device {
        let device = Device(name, account: self.account, directory: self.directory)
        self.on(device) {
            device.store.update(self.chat) { $0.key = LumigramPeerKey.Key(fingerprint: "THEIRS", publicKey: "theirs", messageId: 1) }
        }
        return device
    }

    private func on(_ device: Device, _ f: () -> Void) {
        self.current = device
        f()
        self.current = nil
    }

    private func write(_ device: Device, peer: Int64, entry: LumigramPeerKey) {
        let item = LumigramSyncItem(name: "\(device.account):\(peer):\(device.id)", data: try! JSONEncoder().encode(LumigramEncryptionSync.shared(entry)), generation: device.generation)
        device.view[item.name] = item
        self.cloud.items[item.name] = item
    }

    /// iCloud brings everything written so far to the device.
    private func receive(_ device: Device) {
        device.view = self.cloud.items
    }

    /// `LumigramSyncKeychain.pull` for one device.
    private func pull(_ device: Device) {
        self.on(device) {
            let items = Array(device.view.values)
            if let time = LumigramEncryptionSync.reset(in: items, after: device.generation) {
                guard device.store.clear(before: time) != nil else {
                    return
                }
                device.generation = time
            }
            let (mine, others) = LumigramEncryptionSync.copies(in: items, account: device.account, device: device.id, generation: device.generation)
            let changed = Set(device.store.merge(others, mine: mine, mergeKeys: { stored, _ in stored }))
            for (peer, entry) in device.store.unsent(mine: mine) where !changed.contains(peer) {
                self.write(device, peer: peer, entry: entry)
            }
        }
    }

    /// The lock in the chat's top bar.
    private func tapLock(_ device: Device) {
        self.on(device) {
            if LumigramEncryptionRules.lock(device.store.peer(self.chat)) == .notEncrypted {
                device.store.update(self.chat) { LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN", strict: false) }
            } else {
                device.store.update(self.chat) { LumigramEncryptionRules.turnOff(&$0) }
            }
        }
        Thread.sleep(forTimeInterval: 0.002)
    }

    /// Reset Encryption on `device` (`LumigramSyncKeychain.resetEverywhere` and the device's own wipe).
    private func reset(_ device: Device) {
        let now = Date().timeIntervalSince1970
        self.cloud.items = [:]
        device.generation = now
        let marker = LumigramSyncItem(name: LumigramEncryptionSync.resetItem, data: Data(String(now).utf8), generation: now)
        self.cloud.items[marker.name] = marker
        device.view = self.cloud.items
        device.store.removeAll()
        Thread.sleep(forTimeInterval: 0.002)
    }

    private func lock(_ device: Device) -> LumigramChatLock {
        return LumigramEncryptionRules.lock(device.store.peer(self.chat))
    }

    /// The owner's report: the phone encrypts, Reset was pressed on the phone earlier, the pad turns the chat on
    /// before the reset reaches it, and after the pad is opened again the chat is still encrypted there.
    func testAChoiceAfterAResetOutlivesTheResetArrivingLater() {
        let phone = self.device("phone")
        let pad = self.device("pad")
        self.tapLock(phone)
        self.pull(phone)
        self.receive(pad)
        self.pull(pad)
        XCTAssertEqual(self.lock(pad), .encrypted, "the phone's choice reached the pad")

        self.reset(phone)
        self.tapLock(phone)
        XCTAssertEqual(self.lock(phone), .waiting, "their key comes back with their next key message")
        self.on(phone) { phone.store.update(self.chat) { $0.key = LumigramPeerKey.Key(fingerprint: "THEIRS", publicKey: "theirs", messageId: 1) } }
        self.pull(phone)

        // The pad hasn't heard of the reset yet: it turned the chat off and on again since.
        self.tapLock(pad)
        self.tapLock(pad)
        XCTAssertEqual(self.lock(pad), .encrypted)
        pad.relaunch()
        self.receive(pad)
        self.pull(pad)
        XCTAssertEqual(self.lock(pad), .encrypted, "a choice made after the reset stays")
        pad.relaunch()
        self.pull(pad)
        XCTAssertEqual(self.lock(pad), .encrypted, "the reset is taken in once")

        self.receive(phone)
        self.pull(phone)
        XCTAssertEqual(self.lock(phone), .encrypted)
    }

    /// What was chosen before the reset goes on every device, whenever the reset reaches it.
    func testWhatCameBeforeTheResetGoes() {
        let phone = self.device("phone")
        let pad = self.device("pad")
        self.tapLock(pad)
        self.on(pad) { pad.store.update(self.chat) { $0.strict = true; $0.verified = true } }
        self.pull(pad)
        self.reset(phone)
        self.receive(pad)
        self.pull(pad)
        XCTAssertEqual(self.lock(pad), .notEncrypted)
        XCTAssertNil(pad.store.all[self.chat], "nothing of the chat was chosen after the reset")
        XCTAssertEqual(LumigramEncryptedChats.peers(account: self.account), [], "TelegramCore's set follows")

        // A copy the pad wrote before it heard of the reset doesn't bring anything back to the phone.
        self.receive(phone)
        self.pull(phone)
        XCTAssertNil(phone.store.all[self.chat])
    }

    /// A chat turned on after the reset keeps its key; what wasn't chosen again (strict, trust) goes.
    func testAfterResetKeepsOnlyLaterChoices() {
        var entry = LumigramPeerKey()
        entry.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1)
        entry = LumigramEncryptionSync.stamp(before: entry, after: { var e = entry; e.strict = true; e.rejected = ["B"]; return e }(), now: 10)
        entry = LumigramEncryptionSync.stamp(before: entry, after: { var e = entry; e.verified = true; e.trusted = true; return e }(), now: 15)
        entry = LumigramEncryptionSync.stamp(before: entry, after: { var e = entry; LumigramEncryptionRules.turnOn(&e, ownFingerprint: "OWN"); return e }(), now: 30)
        XCTAssertNil(LumigramEncryptionSync.afterReset(entry, at: 31))
        let kept = LumigramEncryptionSync.afterReset(entry, at: 20)
        XCTAssertEqual(kept?.enabled, true)
        XCTAssertEqual(kept?.sentOwnKey, "OWN")
        XCTAssertEqual(kept?.key?.fingerprint, "A")
        XCTAssertEqual(kept?.strict, false)
        XCTAssertEqual(kept?.rejected, [])
        XCTAssertEqual(kept?.verified, false)
        XCTAssertEqual(kept?.trusted, false)
        XCTAssertEqual(kept?.sync?.times, ["enabled": 30, "sentOwnKey": 30])
        XCTAssertEqual(kept.flatMap { LumigramEncryptionSync.afterReset($0, at: 20) }, kept, "taking a reset in twice changes nothing")
    }

    /// This device's own last copy brings back a chat its file lost.
    func testOwnCopyBringsBackALostEntry() throws {
        let pad = self.device("pad")
        self.tapLock(pad)
        self.pull(pad)
        try FileManager.default.removeItem(at: pad.file)
        pad.relaunch()
        XCTAssertEqual(self.lock(pad), .notEncrypted)
        self.pull(pad)
        XCTAssertEqual(self.lock(pad), .encrypted)
    }

    /// Two devices, choices on both, Reset on either, iCloud reaching each late, apps closed and opened again: once
    /// everything has arrived, every device follows the last choice made after the last reset.
    func testDevicesFollowTheLastChoiceSinceTheLastReset() {
        var random = SplitMix(seed: 1)
        for round in 0 ..< 120 {
            self.cloud.items = [:]
            let devices = [self.device("phone\(round)"), self.device("pad\(round)")]
            var last: Bool?
            var steps: [String] = []
            for _ in 0 ..< 20 {
                let device = devices[Int(random.next() % 2)]
                switch random.next() % 6 {
                case 0:
                    self.tapLock(device)
                    last = device.store.peer(self.chat).enabled
                    steps.append("\(device.name) taps: \(last!)")
                case 1:
                    self.pull(device)
                    steps.append("\(device.name) looks")
                case 2:
                    device.relaunch()
                    steps.append("\(device.name) reopens")
                case 3 where random.next() % 3 == 0:
                    self.reset(device)
                    last = nil
                    steps.append("\(device.name) resets")
                default:
                    self.receive(device)
                    steps.append("\(device.name) receives")
                }
            }
            for _ in 0 ..< 2 {
                for device in devices {
                    self.receive(device)
                    self.pull(device)
                }
            }
            for device in devices {
                XCTAssertEqual(device.store.peer(self.chat).enabled, last ?? false, "round \(round), \(device.name):\n" + steps.joined(separator: "\n"))
            }
        }
    }
}

/// A seeded generator, so a failing round is the same on every run.
private struct SplitMix {
    var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
