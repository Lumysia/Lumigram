import XCTest
@testable import LumigramCore

final class AccountDeletionTests: XCTestCase {
    /// The six periods Telegram offers, as its own menu lists them.
    private let offered: [Int32] = [30, 90, 180, 365, 548, 730].map { $0 * 24 * 60 * 60 }

    func testOnlyTheLongestPeriodMatches() {
        XCTAssertEqual(self.offered.map { AccountDeletionCheckup.matches($0) }, [false, false, false, false, false, true])
    }

    func testSuggestionIsTheLongestOffer() {
        XCTAssertEqual(AccountDeletionCheckup.suggestedSeconds, self.offered.last)
    }

    func testMonthsAreTheOnesTelegramShows() {
        XCTAssertEqual(self.offered.map { AccountDeletionCheckup.months($0) }, [1, 3, 6, 12, 18, 24])
        XCTAssertEqual(AccountDeletionCheckup.months(0), 1)
        XCTAssertEqual(AccountDeletionCheckup.months(AccountDeletionCheckup.suggestedSeconds), 24)
    }
}
