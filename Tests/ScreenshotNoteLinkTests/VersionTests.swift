import Network
import XCTest
@testable import ScreenshotNoteLink

/// Protocol version mismatch: which app to update, and compatibility of the error message.
final class VersionTests: XCTestCase {
  func testOutdatedSide() {
    XCTAssertNil(LinkOutdated.between(phone: 2, mac: 2))
    XCTAssertEqual(LinkOutdated.between(phone: 2, mac: 1), .macApp)
    XCTAssertEqual(LinkOutdated.between(phone: 1, mac: 2), .phoneApp)
    XCTAssertEqual(LinkOutdated.between(phone: 1, mac: nil), .unknown)
    XCTAssertEqual(LinkOutdated.between(phone: 2, mac: nil), .macApp)
  }

  /// An error without a version (older Mac) is read; an older decoder ignores the new version.
  func testErrorFrameStaysCompatible() throws {
    let legacy = Data(#"{"error":{"_0":"versionMismatch"}}"#.utf8)
    XCTAssertEqual(try JSONDecoder().decode(LinkMessage.self, from: legacy), .error(.versionMismatch))

    let current = try JSONEncoder().encode(LinkMessage.error(.versionMismatch, macVersion: 3))
    XCTAssertEqual(try JSONDecoder().decode(LinkMessage.self, from: current), .error(.versionMismatch, macVersion: 3))
    enum OldMessage: Codable, Equatable { case error(LinkErrorCode) }
    XCTAssertEqual(try JSONDecoder().decode(OldMessage.self, from: current), .error(.versionMismatch))
  }

  func testInviteVersionIsReadableEvenWhenUnsupported() throws {
    let invite = PairingInvite(macID: UUID(), macName: "Mac")
    XCTAssertEqual(PairingInvite.protocolVersion(of: invite.url), linkProtocolVersion)

    for url in [invite.url, invite.legacyURL] {
      let future = try XCTUnwrap(
        URL(
          string: url.absoluteString.replacingOccurrences(
            of: "v=\(linkProtocolVersion)&", with: "v=\(linkProtocolVersion + 1)&")))
      XCTAssertNil(PairingInvite(url: future))
      XCTAssertEqual(PairingInvite.protocolVersion(of: future), linkProtocolVersion + 1)
    }
    XCTAssertNil(PairingInvite.protocolVersion(of: URL(string: "https://example.com/pair?v=1")!))
  }

  func testDiscoveredMacVersion() {
    let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: 1)
    XCTAssertNil(DiscoveredMac(name: "A", macID: nil, endpoint: endpoint, version: linkProtocolVersion).outdated)
    XCTAssertEqual(
      DiscoveredMac(name: "B", macID: nil, endpoint: endpoint, version: linkProtocolVersion + 1).outdated, .phoneApp)
    XCTAssertNil(DiscoveredMac(name: "C", macID: nil, endpoint: endpoint).outdated)
  }

  /// The Mac rejects hello for a version mismatch; the iPhone learns which app to update.
  func testPhoneReportsWhichAppToUpdate() async throws {
    for (macVersion, expected) in [
      (linkProtocolVersion + 1, LinkOutdated.phoneApp), (linkProtocolVersion - 1, .macApp), (nil, .unknown),
    ] as [(Int?, LinkOutdated)] {
      let deviceID = UUID()
      let mac = PairedMac(macID: UUID(), macName: "Test", deviceKey: LinkCrypto.randomBytes(32))
      let listener = try LinkListener(
        macID: mac.macID, macName: "Test",
        keys: [LinkCrypto.deviceIdentity(deviceID): LinkCrypto.devicePSK(mac.deviceKey)], advertise: false)
      let ready = expectation(description: "listener ready")
      listener.onState = { if case .ready = $0 { ready.fulfill() } }
      listener.onConnection = { c in
        c.onFrame = { frame in
          if case .hello = frame.message { c.send(Frame(.error(.versionMismatch, macVersion: macVersion))) }
        }
      }
      listener.start()
      await fulfillment(of: [ready], timeout: 5)
      defer { listener.cancel() }
      let port = try XCTUnwrap(listener.port)
      do {
        _ = try await PhoneLink(deviceID: deviceID, deviceName: "Phone").connect(
          to: mac, endpoint: .hostPort(host: "127.0.0.1", port: port))
        XCTFail("connected despite a version mismatch")
      } catch PhoneLinkError.outdated(let side) {
        XCTAssertEqual(side, expected, "mac version \(String(describing: macVersion))")
      }
    }
  }
}
