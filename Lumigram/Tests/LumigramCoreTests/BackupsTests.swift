import XCTest
@testable import LumigramCore

final class BackupsTests: XCTestCase {
    func testNamesCarryTheirTimeAndSortByIt() {
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let name = LumigramBackups.name(at: date)
        XCTAssertTrue(LumigramBackups.isBackup(name))
        XCTAssertEqual(LumigramBackups.date(name), date)
        XCTAssertLessThan(LumigramBackups.name(at: date), LumigramBackups.name(at: date.addingTimeInterval(1.0)))
        XCTAssertFalse(LumigramBackups.isBackup("encrypted.pgp"))
        XCTAssertFalse(LumigramBackups.isBackup("Lumigram Backup notes.pgp"))
    }

    func testOnlyBackupsBeyondTheNewestFewAreSurplus() {
        let names = (0 ..< 5).map { LumigramBackups.name(at: Date(timeIntervalSince1970: Double($0) * 86_400.0)) }
        let surplus = LumigramBackups.surplus(names.shuffled() + ["photo.jpg", "Lumigram Backup.pgp"])
        XCTAssertEqual(Set(surplus), Set(names.prefix(2)))
        XCTAssertEqual(LumigramBackups.surplus(Array(names.prefix(3))), [])
    }

    func testDueWeekly() {
        XCTAssertTrue(LumigramBackups.isDue(last: nil, now: Date().timeIntervalSince1970))
        XCTAssertFalse(LumigramBackups.isDue(last: 100.0, now: 100.0 + LumigramBackups.interval - 1.0))
        XCTAssertTrue(LumigramBackups.isDue(last: 100.0, now: 100.0 + LumigramBackups.interval))
    }

    func testSettingsBackupCarriesSyncedSettingsAndRestoreSendsThemOn() {
        let suite = "lumigram.tests.backup.\(UUID().uuidString)"
        let settings = LumigramSettings(defaults: UserDefaults(suiteName: suite)!)
        settings[.hideStories] = true
        settings[.speedBoost] = 2
        settings[.invisibleInkChats] = ["1:2"]
        settings[.sendWithReturn] = true
        settings[.autoBackup] = true
        let values = settings.backup()
        XCTAssertEqual(values[LumigramSettings.Keys.hideStories.name] as? Bool, true)
        XCTAssertEqual(values[LumigramSettings.Keys.speedBoost.name] as? Int, 2)
        XCTAssertEqual(values[LumigramSettings.Keys.invisibleInkChats.name] as? [String], ["1:2"])
        XCTAssertNil(values[LumigramSettings.Keys.sendWithReturn.name], "device-only settings stay on the device")
        XCTAssertNil(values[LumigramSettings.Keys.autoBackup.name])

        let data = try! PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        let restored = LumigramSettings(defaults: UserDefaults(suiteName: suite + ".new")!)
        var sent: [String] = []
        restored.chosen = { name, _ in sent.append(name) }
        var read = try! PropertyListSerialization.propertyList(from: data, format: nil) as! [String: Any]
        read[LumigramSettings.Keys.encryptionKeySync.name] = false
        restored.restore(read)
        XCTAssertTrue(restored[.hideStories])
        XCTAssertEqual(restored[.speedBoost], 2)
        XCTAssertEqual(restored[.invisibleInkChats], ["1:2"])
        XCTAssertTrue(restored[.encryptionKeySync], "only settings that sync are taken from a backup")
        XCTAssertEqual(Set(sent), Set(values.keys))
    }
}
