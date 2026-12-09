import XCTest
@testable import ScreenshotNoteLink

final class ReminderTests: XCTestCase {
  let start = Date(timeIntervalSince1970: 1_000_000)

  func testFirstReminderTwoHoursAfterStart() {
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: start), start.addingTimeInterval(7200))
  }

  func testRewoundStartCountsFromRealStart() {
    // Minutka posunula začátek o hodinu zpět: připomínka za hodinu.
    let now = start.addingTimeInterval(3600)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(7200))
  }

  func testContinueSchedulesNextMultiple() {
    // „Pokračovat“ chvíli po první připomínce → za další 2 h.
    let now = start.addingTimeInterval(7200 + 30)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(14400))
    XCTAssertEqual(RecordingReminder.hours(startedAt: start, at: start.addingTimeInterval(14400)), 4)
  }

  func testNeverFiresRightAway() {
    // Těsně před termínem se plánuje až další.
    let now = start.addingTimeInterval(7200 - 10)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(14400))
  }

  func testFutureStartTreatedAsNow() {
    let now = start.addingTimeInterval(-600)
    XCTAssertEqual(RecordingReminder.nextFire(startedAt: start, now: now), start.addingTimeInterval(7200))
  }
}
