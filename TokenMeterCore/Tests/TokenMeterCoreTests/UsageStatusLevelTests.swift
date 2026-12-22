import XCTest
@testable import TokenMeterCore

final class UsageStatusLevelTests: XCTestCase {

    /// The level follows the percentage the UI shows, so one displayed number
    /// never maps to two levels.
    func testLevelFollowsTheDisplayedPercentAtEachBoundary() {
        // Shown as "20%": both sides of the raw boundary must agree.
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.196), .caution)
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.200), .caution)
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.204), .caution)
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.194), .warning) // "19%"

        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.096), .warning) // "10%"
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.094), .critical) // "9%"

        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.496), .normal) // "50%"
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0.494), .caution) // "49%"

        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 0), .critical)
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: 1), .normal)
        XCTAssertEqual(UsageStatusLevel.from(remainingRatio: nil), .unknown)
    }

    func testDisplayPercentRoundsToNearestWholePercent() {
        XCTAssertEqual(UsageStatusLevel.displayPercent(0.196), 20)
        XCTAssertEqual(UsageStatusLevel.displayPercent(0.194), 19)
        XCTAssertEqual(UsageStatusLevel.displayPercent(1), 100)
    }
}
