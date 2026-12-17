import XCTest
@testable import ScreenshotNoteLink

final class LiveActivityPlanTests: XCTestCase {
  typealias E = LiveActivityPlan.Existing

  func testStartsWhenNoneExists() {
    XCTAssertEqual(LiveActivityPlan.steps(recordingKey: "a", ended: false, enabled: true, existing: []), [.request])
  }

  func testNoRecordingOrDisabledRemovesAll() {
    let existing = [E(id: "1", key: "a", phase: .live), E(id: "2", key: "b", phase: .ended)]
    XCTAssertEqual(
      LiveActivityPlan.steps(recordingKey: nil, ended: false, enabled: true, existing: existing),
      [.remove(id: "1"), .remove(id: "2")])
    XCTAssertEqual(
      LiveActivityPlan.steps(recordingKey: "a", ended: false, enabled: false, existing: existing),
      [.remove(id: "1"), .remove(id: "2")])
  }

  func testUpdatesRunningAndDropsOthers() {
    let existing = [
      E(id: "1", key: "old", phase: .live), E(id: "2", key: "a", phase: .live), E(id: "3", key: "a", phase: .live),
    ]
    XCTAssertEqual(
      LiveActivityPlan.steps(recordingKey: "a", ended: false, enabled: true, existing: existing),
      [.remove(id: "1"), .update(id: "2"), .remove(id: "3")])
  }

  func testEndedRecordingShowsEndedOnce() {
    let existing = [E(id: "1", key: "a", phase: .live), E(id: "2", key: "a", phase: .ended)]
    XCTAssertEqual(
      LiveActivityPlan.steps(recordingKey: "a", ended: true, enabled: true, existing: existing), [.showEnded(id: "1")])
  }

  func testReplacesActivityEndedBySystemLimit() {
    // After 8 h iOS ends the activity; recording goes on and gets a new one.
    let existing = [E(id: "1", key: "a", phase: .ended)]
    XCTAssertEqual(
      LiveActivityPlan.steps(recordingKey: "a", ended: false, enabled: true, existing: existing),
      [.remove(id: "1"), .request])
  }
}
