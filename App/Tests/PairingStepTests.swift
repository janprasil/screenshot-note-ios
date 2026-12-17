import ScreenshotNoteLink
import XCTest

@testable import Screenshot_Note

@MainActor
final class PairingStepTests: XCTestCase {
  func testStep() {
    XCTAssertEqual(PairingView.Step.of(paired: "Mac", needsConsent: true, consented: false), .done(macName: "Mac"))
    XCTAssertEqual(PairingView.Step.of(paired: nil, needsConsent: true, consented: false), .consent)
    XCTAssertEqual(PairingView.Step.of(paired: nil, needsConsent: true, consented: true), .pairing)
    XCTAssertEqual(PairingView.Step.of(paired: nil, needsConsent: false, consented: false), .pairing)
  }

  func testMessages() {
    XCTAssertEqual(
      PairingView.message(for: PhoneLinkError.rejected(.pairingDeclined), inviteUsed: true),
      LinkErrorCode.pairingDeclined.message)
    XCTAssertNil(PairingView.message(for: CancellationError(), inviteUsed: true))
    XCTAssertNotNil(PairingView.message(for: PhoneLinkError.timeout, inviteUsed: false))
    // Before the code was shown the invite stays valid, after it it is used up.
    XCTAssertNotEqual(
      PairingView.message(for: PhoneLinkError.closed, inviteUsed: true),
      PairingView.message(for: PhoneLinkError.closed, inviteUsed: false))
  }
}
