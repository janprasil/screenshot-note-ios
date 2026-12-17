import CoreGraphics
import XCTest
@testable import ScreenshotNoteLink

final class CaptureRegionTests: XCTestCase {
  func testEnclosingTakesTheBoundingBoxAndClampsToTheScreen() throws {
    let circle = (0..<36).map { i -> CGPoint in
      let a = Double(i) * .pi / 18
      return CGPoint(x: 0.5 + 0.2 * cos(a), y: 0.4 + 0.1 * sin(a))
    }
    let region = try XCTUnwrap(CaptureRegion.enclosing(circle))
    XCTAssertEqual(region.x, 0.3, accuracy: 1e-9)
    XCTAssertEqual(region.y, 0.3, accuracy: 1e-9)
    XCTAssertEqual(region.width, 0.4, accuracy: 1e-9)
    XCTAssertEqual(region.height, 0.2, accuracy: 1e-9)
    // Stroke across the edge: the region ends at the edge of the area.
    let edge = try XCTUnwrap(CaptureRegion.enclosing([CGPoint(x: -0.2, y: 0.5), CGPoint(x: 0.3, y: 1.4)]))
    XCTAssertEqual(edge, CaptureRegion(x: 0, y: 0.5, width: 0.3, height: 0.5))
  }

  func testTapOrLineIsNoRegion() {
    XCTAssertNil(CaptureRegion.enclosing([]))
    XCTAssertNil(CaptureRegion.enclosing([CGPoint(x: 0.5, y: 0.5)]))
    // A horizontal line has no height.
    XCTAssertNil(CaptureRegion.enclosing([CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.9, y: 0.505)]))
    XCTAssertNil(CaptureRegion.enclosing([CGPoint(x: .nan, y: 0.5), CGPoint(x: .infinity, y: 0.1)]))
  }

  func testRectInDisplayPointsRoundsOutwardAndStaysOnTheDisplay() throws {
    // Second display to the right of the main one, global Quartz points.
    let bounds = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
    let rect = try XCTUnwrap(CaptureRegion(x: 0.25, y: 0.5, width: 0.1001, height: 0.25).rect(in: bounds))
    XCTAssertEqual(rect, CGRect(x: 1992, y: 540, width: 193, height: 270))
    let whole = try XCTUnwrap(CaptureRegion(x: 0, y: 0, width: 1, height: 1).rect(in: bounds))
    XCTAssertEqual(whole, bounds)
  }

  func testMalformedRegionMeansWholeDisplay() {
    let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
    for region in [
      CaptureRegion(x: -0.1, y: 0, width: 0.5, height: 0.5), CaptureRegion(x: 0.8, y: 0, width: 0.5, height: 0.5),
      CaptureRegion(x: 0, y: 0, width: 0.001, height: 0.5), CaptureRegion(x: .nan, y: 0, width: 0.5, height: 0.5),
    ] {
      XCTAssertFalse(region.isWellFormed, "\(region)")
      XCTAssertNil(region.rect(in: bounds), "\(region)")
    }
  }

  func testRequestWithoutRegionDecodesAndOldFieldsStay() throws {
    let request = CaptureRequest(
      seriesID: UUID(), displayID: 7, target: .existing(id: "s"),
      region: CaptureRegion(x: 0.1, y: 0.2, width: 0.3, height: 0.4))
    let decoded = try JSONDecoder().decode(CaptureRequest.self, from: JSONEncoder().encode(request))
    XCTAssertEqual(decoded, request)
    // A message from an older app lacks the field.
    var old = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
    old["region"] = nil
    let legacy = try JSONDecoder().decode(CaptureRequest.self, from: JSONSerialization.data(withJSONObject: old))
    XCTAssertNil(legacy.region)
    XCTAssertEqual(legacy.displayID, 7)
  }

  func testCaptureResultRegionIsOptionalBothWays() throws {
    // An older Mac's answer lacks the field: the whole display.
    let old = #"{"requestID":"8E9A9C55-2D5D-4B47-9F0A-3C7A1D9E2B10","indexInSeries":1}"#
    XCTAssertNil(try JSONDecoder().decode(CaptureResult.self, from: Data(old.utf8)).region)
    let region = CaptureRegion(x: 0.1, y: 0.2, width: 0.3, height: 0.4)
    let result = CaptureResult(requestID: UUID(), indexInSeries: 2, region: region)
    XCTAssertEqual(try JSONDecoder().decode(CaptureResult.self, from: JSONEncoder().encode(result)).region, region)
  }
}
