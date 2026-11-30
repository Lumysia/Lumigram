import Foundation
import XCTest
@testable import LumigramEncryptionRules

/// A Keychain in memory: items are unique by account, fingerprint and sync, like generic passwords.
private final class FakeKeychain: LumigramKeyBackend {
    var items: [Int64: [LumigramStoredKey]] = [:]
    var failAdds = false
    var log: [String] = []
    var readable = true

    func keys(account: Int64) -> [LumigramStoredKey]? {
        return self.readable ? self.items[account] ?? [] : nil
    }

    func add(_ key: LumigramStoredKey, account: Int64) -> Bool {
        self.log.append("add \(key.fingerprint ?? "legacy") \(key.synchronizable)")
        if self.failAdds || (self.items[account] ?? []).contains(where: { $0.fingerprint == key.fingerprint && $0.synchronizable == key.synchronizable }) {
            return false
        }
        self.items[account, default: []].append(key)
        return true
    }

    func touch(_ key: LumigramStoredKey, account: Int64, added: Double) -> Bool {
        self.log.append("touch \(key.fingerprint ?? "legacy")")
        guard let index = self.items[account]?.firstIndex(of: key) else {
            return false
        }
        self.items[account]![index].added = added
        return true
    }

    func replace(_ key: LumigramStoredKey, secretKey: String, account: Int64) -> Bool {
        self.log.append("replace \(key.fingerprint ?? "legacy")")
        guard let index = self.items[account]?.firstIndex(of: key) else {
            return false
        }
        self.items[account]![index].secretKey = secretKey
        return true
    }

    func delete(_ key: LumigramStoredKey, account: Int64) -> Bool {
        self.log.append("delete \(key.fingerprint ?? "legacy") \(key.synchronizable)")
        self.items[account]?.removeAll { $0 == key }
        return true
    }
}

final class OwnKeysTests: XCTestCase {
    private var clock = 100.0

    private func keys(_ keychain: FakeKeychain) -> LumigramOwnKeys {
        return LumigramOwnKeys(backend: keychain, fingerprint: { $0.hasPrefix("secret ") ? String($0.dropFirst(7).prefix(while: { $0 != "+" })) : nil }, now: {
            self.clock += 1
            return self.clock
        })
    }

    /// H5: a new key never replaces another one; the newest is in use, the others still decrypt.
    func testSavingAddsAndNeverDeletes() {
        let keychain = FakeKeychain()
        let own = self.keys(keychain)
        XCTAssertTrue(own.save(secretKey: "secret A", fingerprint: "A", account: 1, synchronizable: true))
        XCTAssertTrue(own.save(secretKey: "secret B", fingerprint: "B", account: 1, synchronizable: true))
        XCTAssertEqual(own.load(account: 1)?.map(\.fingerprint), ["B", "A"])
        XCTAssertFalse(keychain.log.contains { $0.hasPrefix("delete") })
        // Taking an older key back makes it the one in use again.
        XCTAssertTrue(own.save(secretKey: "secret A", fingerprint: "A", account: 1, synchronizable: true))
        XCTAssertEqual(own.load(account: 1)?.first?.fingerprint, "A")
        XCTAssertEqual(own.load(account: 2)?.count, 0)
    }

    /// A key gains a post-quantum subkey in place: same fingerprint, same order, nothing added or deleted. A
    /// "newer copy" with another fingerprint is refused.
    func testUpgradeReplacesInPlace() {
        let keychain = FakeKeychain()
        let own = self.keys(keychain)
        XCTAssertTrue(own.save(secretKey: "secret A", fingerprint: "A", account: 1, synchronizable: true))
        XCTAssertTrue(own.save(secretKey: "secret B", fingerprint: "B", account: 1, synchronizable: true))
        XCTAssertTrue(own.upgrade(account: 1) { $0 + "+pq" })
        XCTAssertEqual(own.load(account: 1)?.map(\.secretKey), ["secret B+pq", "secret A+pq"])
        XCTAssertFalse(keychain.log.contains { $0.hasPrefix("delete") || $0.hasPrefix("add secret") })
        XCTAssertFalse(own.upgrade(account: 1) { _ in "secret C" })
        XCTAssertFalse(own.upgrade(account: 1) { $0 })
        XCTAssertEqual(own.load(account: 1)?.map(\.secretKey), ["secret B+pq", "secret A+pq"])
    }

    func testFailedAddLosesNothing() {
        let keychain = FakeKeychain()
        let own = self.keys(keychain)
        XCTAssertTrue(own.save(secretKey: "secret A", fingerprint: "A", account: 1, synchronizable: false))
        keychain.failAdds = true
        XCTAssertFalse(own.save(secretKey: "secret B", fingerprint: "B", account: 1, synchronizable: false))
        XCTAssertFalse(own.applySync(true, account: 1))
        XCTAssertEqual(own.load(account: 1)?.map(\.fingerprint), ["A"])
        XCTAssertEqual(own.load(account: 1)?.first?.synchronizable, false)
    }

    /// The sync switch stores the new form first and deletes the old form only after that worked.
    func testSyncSwitchAddsBeforeDeleting() {
        let keychain = FakeKeychain()
        let own = self.keys(keychain)
        let _ = own.save(secretKey: "secret A", fingerprint: "A", account: 1, synchronizable: true)
        keychain.log = []
        XCTAssertTrue(own.applySync(false, account: 1))
        XCTAssertEqual(keychain.log, ["add A false", "delete A true"])
        XCTAssertEqual(keychain.items[1]?.map(\.synchronizable), [false])
    }

    /// The first version's item (no fingerprint in it) moves to the current form without a moment without a key.
    func testFirstVersionItemIsMoved() {
        let keychain = FakeKeychain()
        keychain.items[1] = [LumigramStoredKey(fingerprint: nil, secretKey: "secret OLD", synchronizable: true, added: 0)]
        let own = self.keys(keychain)
        XCTAssertEqual(own.load(account: 1)?.map(\.fingerprint), ["OLD"])
        XCTAssertEqual(keychain.log, ["add OLD true", "delete legacy true"])
        keychain.items[1] = [LumigramStoredKey(fingerprint: nil, secretKey: "secret OLD", synchronizable: true, added: 0)]
        keychain.failAdds = true
        keychain.log = []
        XCTAssertEqual(own.load(account: 1)?.map(\.secretKey), ["secret OLD"], "still usable when the move fails")
        XCTAssertFalse(keychain.log.contains { $0.hasPrefix("delete") })
    }

    func testUnreadableKeychainIsNotEmpty() {
        let keychain = FakeKeychain()
        keychain.readable = false
        XCTAssertNil(self.keys(keychain).load(account: 1))
    }
}
