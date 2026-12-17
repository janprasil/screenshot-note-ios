import ScreenshotNoteLink
import XCTest

@testable import Screenshot_Note

@MainActor
final class ConnectFailureTests: XCTestCase {
  func testCancelledShowsNothing() {
    XCTAssertNil(AppModel.connectFailure(CancellationError()))
  }

  func testVerifiedRejectionDoesNotRetry() throws {
    let f = try XCTUnwrap(AppModel.connectFailure(PhoneLinkError.rejected(.versionMismatch)))
    XCTAssertEqual(f.message, LinkErrorCode.versionMismatch.message)
    XCTAssertFalse(f.retry)
  }

  func testUnverifiedAndTransientRetry() throws {
    XCTAssertTrue(try XCTUnwrap(AppModel.connectFailure(PhoneLinkError.unverified)).retry)
    XCTAssertTrue(try XCTUnwrap(AppModel.connectFailure(PhoneLinkError.timeout)).retry)
    XCTAssertNotEqual(
      AppModel.connectFailure(PhoneLinkError.unverified)?.message,
      AppModel.connectFailure(PhoneLinkError.timeout)?.message)
  }
}

@MainActor
final class QueuedBatchRulesTests: XCTestCase {
  private let home = UUID()
  private let other = UUID()

  private func batch(_ status: QueuedBatch.Status, for macID: UUID, attemptedOn: [UUID]? = nil) -> QueuedBatch {
    var b = QueuedBatch(
      id: UUID(), macID: macID, target: .existing(id: "S"), targetTitle: "S", assetIDs: ["a"], createdAt: Date())
    b.status = status
    b.attemptedOn = attemptedOn
    return b
  }

  func testCanReroute() {
    XCTAssertTrue(batch(.failed, for: home).canReroute(to: home))
    XCTAssertTrue(batch(.waiting, for: other).canReroute(to: home))
    XCTAssertFalse(batch(.waiting, for: home).canReroute(to: home))
    XCTAssertFalse(batch(.sending, for: other).canReroute(to: home))
    XCTAssertFalse(batch(.delivered, for: other).canReroute(to: home))
  }

  func testMaybeElsewhere() {
    XCTAssertFalse(batch(.waiting, for: other).maybeElsewhere(than: home))
    // The Mac that answered with a failure surely does not have it.
    XCTAssertFalse(batch(.failed, for: other, attemptedOn: [other]).maybeElsewhere(than: home))
    // A waiting batch started on another Mac may have arrived there without an answer.
    XCTAssertTrue(batch(.waiting, for: other, attemptedOn: [other]).maybeElsewhere(than: home))
    XCTAssertFalse(batch(.waiting, for: other, attemptedOn: [home]).maybeElsewhere(than: home))
  }

  func testRetryable() {
    var b = batch(.failed, for: home)
    XCTAssertTrue(b.retryable)
    b.result = BatchResult(batchID: b.id, sessionID: nil, delivered: 0, failure: .unknownSession)
    XCTAssertFalse(b.retryable)
  }
}

final class RecordingOpenSessionTests: XCTestCase {
  private func recording(_ target: SessionRef) -> RecordingState {
    RecordingState(startedAt: Date(), macID: UUID(), target: target, targetTitle: "T")
  }
  private func library(open: String?) -> LibrarySnapshot {
    LibrarySnapshot(
      sessions: [
        SessionInfo(id: "saved", title: "Saved", updatedAt: Date()),
        open.map { SessionInfo(id: $0, title: "Open", updatedAt: Date(), isOpenOnMac: true) },
      ].compactMap { $0 }, folders: [])
  }

  func testNewSessionWhileAnotherIsOpenIsBlocked() {
    XCTAssertEqual(recording(.newSession()).otherOpenSession(in: library(open: "abc"))?.id, "abc")
    XCTAssertEqual(recording(.existing(id: "saved")).otherOpenSession(in: library(open: "abc"))?.id, "abc")
  }

  func testRecordingIntoTheOpenSessionOrWithNothingOpenGoesThrough() {
    XCTAssertNil(recording(.existing(id: "ABC")).otherOpenSession(in: library(open: "abc")))
    XCTAssertNil(recording(.newSession()).otherOpenSession(in: library(open: nil)))
  }
}
