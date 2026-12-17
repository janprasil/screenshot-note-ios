import XCTest
@testable import ScreenshotNoteLink

final class ReminderTests: XCTestCase {
  let start = Date(timeIntervalSince1970: 1_000_000)

  func testFirstReminderTwoHoursAfterStart() {
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: start), start.addingTimeInterval(7200))
  }

  func testRewoundStartCountsFromRealStart() {
    // The timer moved the start an hour back: reminder in an hour.
    let now = start.addingTimeInterval(3600)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(7200))
  }

  func testContinueSchedulesNextMultiple() {
    // "Continue" shortly after the first reminder → in another 2 h.
    let now = start.addingTimeInterval(7200 + 30)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(14400))
    XCTAssertEqual(RecordingReminder.hours(startedAt: start, at: start.addingTimeInterval(14400)), 4)
  }

  func testNeverFiresRightAway() {
    // Right before the due time the next one is scheduled.
    let now = start.addingTimeInterval(7200 - 10)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(14400))
  }

  func testFutureStartTreatedAsNow() {
    let now = start.addingTimeInterval(-600)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(7200))
  }
}
