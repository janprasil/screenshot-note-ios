import XCTest
@testable import ScreenshotNoteLink

final class RewindTests: XCTestCase {
  func testQuartersGoCounterclockwise() {
    XCTAssertEqual(RewindDialMath.minutes(dx: 0, dy: -100, current: 0), 0)
    XCTAssertEqual(RewindDialMath.minutes(dx: -100, dy: 0, current: 10), 15)
    XCTAssertEqual(RewindDialMath.minutes(dx: 0, dy: 100, current: 30), 30)
    XCTAssertEqual(RewindDialMath.minutes(dx: 100, dy: 0, current: 40), 45)
  }

  func testDoesNotJumpAcrossZero() {
    // From zero to the right (clockwise) stays zero, not 59.
    XCTAssertEqual(RewindDialMath.minutes(dx: 10, dy: -100, current: 0), 0)
    // From the end further past twelve stays 60.
    XCTAssertEqual(RewindDialMath.minutes(dx: -10, dy: -100, current: 58), 60)
    XCTAssertEqual(RewindDialMath.minutes(dx: 0, dy: -100, current: 55), 60)
  }

  func testVoiceOverStepsStayInRange() {
    XCTAssertEqual(RewindDialMath.adjusted(0, increment: true), 5)
    XCTAssertEqual(RewindDialMath.adjusted(58, increment: true), 60)
    XCTAssertEqual(RewindDialMath.adjusted(3, increment: false), 0)
    XCTAssertEqual(RewindDialMath.adjusted(60, increment: false), 55)
  }
}
