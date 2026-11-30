import XCTest
@testable import LumigramEncryptionRules
import LumigramBase
import LumigramCore

/// Encrypted files are decrypted without a tap only near the screen and within Telegram's automatic download limits.
final class AutoDecryptTests: XCTestCase {
    private let limit: Int64 = 50 * 1024 * 1024
    private let mb: Int64 = 1024 * 1024

    private func decrypts(chatEncrypts: Bool = true, ours: Bool = false, downloaded: Bool = false, limits: [Int64], size: Int64? = 100_000) -> Bool {
        return LumigramEncryptionRules.decryptsWithoutTap(chatEncrypts: chatEncrypts, ours: ours, downloaded: downloaded, autoDownloadLimits: limits, size: size, limit: self.limit)
    }

    func testMostGenerousLimitWins() {
        // Photos 1 MB, videos 10 MB, files 3 MB: a 8 MB file fits the video limit.
        XCTAssertTrue(self.decrypts(limits: [1 * self.mb, 10 * self.mb, 3 * self.mb], size: 8 * self.mb))
        XCTAssertFalse(self.decrypts(limits: [1 * self.mb, 10 * self.mb, 3 * self.mb], size: 11 * self.mb))
        // Only photos on (1 MB).
        XCTAssertTrue(self.decrypts(limits: [1 * self.mb], size: self.mb))
        XCTAssertFalse(self.decrypts(limits: [1 * self.mb], size: self.mb + 1))
    }

    func testAutomaticDownloadOffMeansTap() {
        XCTAssertFalse(self.decrypts(limits: []))
    }

    func testNeverAboveFiftyMegabytesWithoutTap() {
        XCTAssertFalse(self.decrypts(limits: [Int64(Int32.max)], size: self.limit + 1))
        XCTAssertTrue(self.decrypts(limits: [Int64(Int32.max)], size: self.limit))
        XCTAssertFalse(self.decrypts(limits: [10 * self.mb], size: nil))
        XCTAssertFalse(self.decrypts(limits: [10 * self.mb], size: -1))
    }

    func testDownloadedByHandIsDecrypted() {
        XCTAssertTrue(self.decrypts(downloaded: true, limits: [], size: self.limit * 4))
    }

    func testNothingInAChatThatDoesNotEncrypt() {
        XCTAssertFalse(self.decrypts(chatEncrypts: false, downloaded: true, limits: [10 * self.mb]))
        XCTAssertTrue(self.decrypts(chatEncrypts: false, ours: true, limits: [10 * self.mb]))
    }
}
