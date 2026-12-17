import ScreenshotNoteLink
import UIKit
import XCTest

@testable import Screenshot_Note

@MainActor
final class RemoteSeriesTests: XCTestCase {
  private let png = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).pngData { ctx in
    UIColor.red.setFill()
    ctx.fill(CGRect(x: 0, y: 0, width: 4, height: 3))
  }

  private func open(_ id: String, _ title: String = "Open") -> SessionInfo {
    SessionInfo(id: id, title: title, updatedAt: Date(), isOpenOnMac: true)
  }

  func testSessionIDsDifferingOnlyInCaseAreOneSession() {
    let id = UUID().uuidString
    XCTAssertTrue(sameSession(id, id.lowercased()))
    XCTAssertFalse(sameSession(id, UUID().uuidString))
    XCTAssertFalse(sameSession(nil, nil))
    var series = RemoteSeries()
    series.select(.existing(id: id), title: "Open")
    XCTAssertTrue(series.isLocked(to: open(id.lowercased())))
    // The Mac closes it: the target goes back to a new session, also when the case differs.
    _ = series.follow(open: open(id.lowercased(), "Open"))
    _ = series.follow(open: nil)
    if case .new? = series.target {} else { XCTFail("expected a new session") }
  }

  func testRestoredNewSessionIDIsLowerCase() {
    let saved = RemoteSeriesState(
      seriesID: UUID(), macID: UUID(), target: .new(id: "ABC-DEF", title: "", folderID: "Folder", subfolderID: nil),
      title: "New", shots: 1, thumbs: [], updatedAt: Date())
    var series = RemoteSeries()
    series.restore(saved)
    XCTAssertEqual(series.target, .new(id: "abc-def", title: "", folderID: "Folder", subfolderID: nil))
  }

  func testNewSessionIDIsLowerCase() {
    let id = SessionRef.newSession().id
    XCTAssertEqual(id, id.lowercased())
  }

  func testShotCountsAndKeepsLastFourThumbnails() {
    var series = RemoteSeries()
    for i in 1...5 {
      let outcome = series.apply(
        CaptureResult(requestID: UUID(), indexInSeries: i, thumbnail: png), seriesID: series.id, wantedRegion: false)
      XCTAssertEqual(outcome, .added(regionIgnored: false))
    }
    XCTAssertEqual(series.shots, 5)
    XCTAssertEqual(series.thumbs.count, RemoteSeries.maxThumbs)
  }

  func testMacOrderWinsOverLocalCount() {
    var series = RemoteSeries()
    _ = series.apply(CaptureResult(requestID: UUID(), indexInSeries: 7), seriesID: series.id, wantedRegion: false)
    XCTAssertEqual(series.shots, 7)
    XCTAssertTrue(series.thumbs.isEmpty)
  }

  func testAnswerForOlderSeriesIsIgnored() {
    var series = RemoteSeries()
    let old = series.id
    series.reset()
    XCTAssertEqual(
      series.apply(CaptureResult(requestID: UUID(), indexInSeries: 1), seriesID: old, wantedRegion: false), .ignored)
    XCTAssertEqual(series.shots, 0)
  }

  func testRegionIgnoredByOlderMac() {
    var series = RemoteSeries()
    let outcome = series.apply(
      CaptureResult(requestID: UUID(), indexInSeries: 1), seriesID: series.id, wantedRegion: true)
    XCTAssertEqual(outcome, .added(regionIgnored: true))
  }

  func testTargetUnavailableMarksTargetLost() {
    var series = RemoteSeries()
    series.shots = 2
    let outcome = series.apply(
      CaptureResult(requestID: UUID(), failure: .targetUnavailable), seriesID: series.id, wantedRegion: false)
    XCTAssertEqual(outcome, .failed(.targetUnavailable))
    XCTAssertTrue(series.targetLost)
    XCTAssertFalse(series.asksBeforeChange)
    XCTAssertEqual(series.shots, 2)
  }

  func testFollowsOpenSessionAndFallsBackToNewSessionWhenItCloses() {
    var series = RemoteSeries()
    XCTAssertFalse(series.follow(open: open("ABC", "Bug")))
    XCTAssertEqual(series.target, .existing(id: "ABC"))
    XCTAssertEqual(series.title, "Bug")
    XCTAssertTrue(series.isLocked(to: open("abc")))
    XCTAssertFalse(series.follow(open: nil))
    guard case .new = series.target else { return XCTFail("expected a new session") }
  }

  func testSeriesWithShotsKeepsItsTarget() {
    var series = RemoteSeries()
    series.select(.existing(id: "MINE"), title: "Mine")
    series.shots = 1
    XCTAssertFalse(series.follow(open: open("OTHER")))
    XCTAssertEqual(series.target, .existing(id: "MINE"))
    XCTAssertTrue(series.asksBeforeChange)
  }

  func testLostTargetFollowsOpenSessionAndResets() {
    var series = RemoteSeries()
    series.select(.existing(id: "GONE"), title: "Gone")
    series.shots = 3
    series.targetLost = true
    let id = series.id
    XCTAssertTrue(series.follow(open: open("NEW")))
    XCTAssertEqual(series.target, .existing(id: "NEW"))
    XCTAssertEqual(series.shots, 0)
    XCTAssertFalse(series.targetLost)
    XCTAssertNotEqual(series.id, id)
  }

  func testUserPickedTargetIsNotReplacedWhenOpenSessionCloses() {
    var series = RemoteSeries()
    _ = series.follow(open: open("ABC"))
    series.select(.existing(id: "PICKED"), title: "Picked")
    _ = series.follow(open: nil)
    XCTAssertEqual(series.target, .existing(id: "PICKED"))
  }

  func testFinishOnlyResetsTheFinishedSeries() {
    var series = RemoteSeries()
    let first = series.id
    series.shots = 2
    series.select(.existing(id: "OTHER"), title: "Other")
    XCTAssertFalse(series.finish(first))
    XCTAssertFalse(series.finished)
    series.shots = 1
    XCTAssertTrue(series.finish(series.id))
    XCTAssertTrue(series.finished)
    XCTAssertEqual(series.shots, 0)
  }

  func testFinishedNoteClearsWhenTheOpenSessionCloses() {
    var series = RemoteSeries()
    series.useNewSessionIfUnset()
    series.shots = 2
    XCTAssertTrue(series.finish(series.id))
    // The Mac opens the finished series in its window; the phone follows it.
    _ = series.follow(open: open("abc", "Bug"))
    XCTAssertTrue(series.finished)
    _ = series.follow(open: nil)
    XCTAssertFalse(series.finished)
  }

  func testStateRoundTrip() throws {
    var series = RemoteSeries()
    series.select(.existing(id: "S"), title: "Session")
    _ = series.apply(
      CaptureResult(requestID: UUID(), indexInSeries: 1, thumbnail: png), seriesID: series.id, wantedRegion: false)
    let mac = UUID()
    let state = try XCTUnwrap(series.state(macID: mac))
    XCTAssertEqual(state.thumbs, [png])
    var restored = RemoteSeries()
    restored.restore(state)
    XCTAssertEqual(restored.id, series.id)
    XCTAssertEqual(restored.target, series.target)
    XCTAssertEqual(restored.title, "Session")
    XCTAssertEqual(restored.shots, 1)
    XCTAssertEqual(restored.thumbs.count, 1)
  }

  func testNoStateWithoutTarget() {
    XCTAssertNil(RemoteSeries().state(macID: UUID()))
  }
}
