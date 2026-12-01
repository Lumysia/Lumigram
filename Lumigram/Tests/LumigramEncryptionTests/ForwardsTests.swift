import Foundation
import XCTest
import LumigramCore

final class ForwardsTests: XCTestCase {
    override func tearDown() {
        LumigramSettings.shared[.forwardDates] = false
        super.tearDown()
    }

    func testHeaderKeepsTheSignatureWhileDatesAreOff() {
        LumigramSettings.shared[.forwardDates] = false
        XCTAssertEqual(LumigramForwards.headerSignature("Ann", date: "Mar 2, 2024"), "Ann")
        XCTAssertNil(LumigramForwards.headerSignature(nil, date: "Mar 2, 2024"))
    }

    func testHeaderAddsTheDateWithOrWithoutASignature() {
        LumigramSettings.shared[.forwardDates] = true
        XCTAssertEqual(LumigramForwards.headerSignature("Ann", date: "Mar 2, 2024"), "Ann, Mar 2, 2024")
        XCTAssertEqual(LumigramForwards.headerSignature(nil, date: "Mar 2, 2024"), "Mar 2, 2024")
    }
}
