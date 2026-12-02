import Foundation
import XCTest
import LumigramBase
import LumigramCore
@testable import LumigramEncryptionRules

final class BackupTests: XCTestCase {
    private let account: Int64 = 7_000_002

    /// A backup carries the entries as they sync; restoring merges them into a new device's empty store.
    func testEncryptionStateSurvivesABackupIntoAnEmptyStore() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("lumigram-backup-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
            LumigramEncryptedChats.set([], account: self.account)
        }
        let old = LumigramEncryptionStore(account: self.account, url: directory.appendingPathComponent("old.json"))
        old.update(1) { $0.key = LumigramPeerKey.Key(fingerprint: "A", publicKey: "a", messageId: 1); LumigramEncryptionRules.turnOn(&$0, ownFingerprint: "OWN") }
        old.update(2) { $0.key = LumigramPeerKey.Key(fingerprint: "B", publicKey: "b", messageId: 1) }

        let carried = try JSONDecoder().decode([Int64: LumigramPeerKey].self, from: JSONEncoder().encode(old.all.mapValues(LumigramEncryptionSync.shared)))
        let new = LumigramEncryptionStore(account: self.account, url: directory.appendingPathComponent("new.json"))
        new.merge(carried.mapValues { [$0] }, mergeKeys: { stored, _ in stored })

        XCTAssertTrue(new.peer(1).enabled)
        XCTAssertEqual(new.peer(1).key?.fingerprint, "A")
        XCTAssertFalse(new.peer(2).enabled)
        XCTAssertEqual(new.peer(2).key?.fingerprint, "B")
    }
}
