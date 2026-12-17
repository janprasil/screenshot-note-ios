import CryptoKit
import Network
import XCTest
@testable import ScreenshotNoteLink

/// Pairing trust: invite, replacing a Mac, queue, service choice and handshake limits.
final class PairingTrustTests: XCTestCase {
  let macID = UUID()

  func mac(_ key: UInt8, id: UUID? = nil) -> PairedMac {
    PairedMac(macID: id ?? macID, macName: "Mac", deviceKey: Data(repeating: key, count: 32))
  }

  func testInviteIsUniversalLinkWithSecretInFragment() throws {
    let invite = PairingInvite(macID: macID, macName: "Jan Mac", expiresAt: Date(timeIntervalSince1970: 2_000_000_000))
    let url = invite.url
    XCTAssertEqual(url.scheme, "https")
    XCTAssertEqual(url.host, PairingInvite.linkHost)
    XCTAssertEqual(url.path, PairingInvite.linkPath)
    XCTAssertNil(url.query, "secret must not travel to the server")
    XCTAssertEqual(PairingInvite(url: url), invite)
    // The built-in scanner reads a QR code from an older Mac app.
    XCTAssertEqual(PairingInvite(url: invite.legacyURL), invite)
    XCTAssertFalse(PairingInvite.isUniversalLink(invite.legacyURL))
    XCTAssertNil(PairingInvite(url: URL(string: "https://evil.example/pair#" + (url.fragment ?? ""))!))
  }

  func testLinkNeedsConsentScannerDoesNot() {
    XCTAssertTrue(PairingTrust.needsConsent(.link))
    XCTAssertFalse(PairingTrust.needsConsent(.scanner))
  }

  func testSameMacIDIsNotReplacedWithoutConsent() {
    let real = mac(1)
    let attacker = mac(2)
    XCTAssertEqual(
      PairingTrust.outcome(for: attacker, paired: [real], active: real.macID), .replace(real, activate: true))
    let kept = PairingTrust.apply(attacker, to: [real], active: real.macID, allowReplace: false)
    XCTAssertEqual(kept.paired, [real])
    XCTAssertFalse(kept.saved)
    let replaced = PairingTrust.apply(attacker, to: [real], active: real.macID, allowReplace: true)
    XCTAssertEqual(replaced.paired, [attacker])
    XCTAssertTrue(replaced.saved)
  }

  func testNewMacDoesNotBecomeActiveWhenOneIsActive() {
    let first = mac(1)
    let second = mac(3, id: UUID())
    let r = PairingTrust.apply(second, to: [first], active: first.macID, allowReplace: false)
    XCTAssertEqual(r.paired, [first, second])
    XCTAssertEqual(r.active, first.macID)
    // The first Mac becomes active.
    XCTAssertEqual(PairingTrust.apply(first, to: [], active: nil, allowReplace: false).active, first.macID)
  }

  func testQueuedBatchOnlyGoesToTheKeyItWasMadeFor() {
    let real = mac(1)
    let attacker = mac(2)
    XCTAssertTrue(PairingTrust.deliverable(batchMacID: macID, batchKeyID: real.keyID, to: real))
    XCTAssertFalse(PairingTrust.deliverable(batchMacID: macID, batchKeyID: real.keyID, to: attacker))
    XCTAssertFalse(PairingTrust.deliverable(batchMacID: UUID(), batchKeyID: nil, to: real))
    XCTAssertFalse(PairingTrust.deliverable(batchMacID: macID, batchKeyID: nil, to: real))
    XCTAssertNotEqual(real.keyID, attacker.keyID)
  }

  func testCandidatesKeepEveryServiceWithTheSameMacID() {
    let a = DiscoveredMac(
      name: " Fake", macID: macID, endpoint: .hostPort(host: "10.0.0.2", port: 1), version: linkProtocolVersion)
    let b = DiscoveredMac(
      name: "Real", macID: macID, endpoint: .hostPort(host: "10.0.0.3", port: 1), version: linkProtocolVersion)
    let other = DiscoveredMac(name: "Other", macID: UUID(), endpoint: .hostPort(host: "10.0.0.4", port: 1))
    XCTAssertEqual(PairingTrust.candidates(for: macID, in: [a, other, b]).map(\.name), [" Fake", "Real"])
  }

  /// The version from Bonjour TXT is not verified: a service announcing another version stays a candidate, only after
  /// the others.
  /// A fake thus cannot trigger an update prompt by itself; the Mac's answer after TLS decides the version.
  func testAdvertisedVersionOnlyOrdersCandidates() {
    let spoof = DiscoveredMac(
      name: "Spoof", macID: macID, endpoint: .hostPort(host: "10.0.0.2", port: 1), version: linkProtocolVersion + 1)
    let real = DiscoveredMac(
      name: "Real", macID: macID, endpoint: .hostPort(host: "10.0.0.3", port: 1), version: linkProtocolVersion)
    XCTAssertNotNil(spoof.outdated)
    XCTAssertEqual(PairingTrust.candidates(for: macID, in: [spoof, real]).map(\.name), ["Real", "Spoof"])
    XCTAssertEqual(PairingTrust.candidates(for: macID, in: [spoof]).map(\.name), ["Spoof"])
  }

  /// A fake service with the same macID (foreign key) does not block the real Mac.
  func testConnectSkipsAFakeServiceAndReachesTheRealMac() async throws {
    let phoneID = UUID()
    let paired = PairedMac(macID: macID, macName: "Mac", deviceKey: LinkCrypto.randomBytes(32))
    let identity = LinkCrypto.deviceIdentity(phoneID)
    let fake = try LinkListener(
      macID: macID, macName: "Fake", keys: [identity: SymmetricKey(size: .bits256)], advertise: false)
    let real = try LinkListener(
      macID: macID, macName: "Real", keys: [identity: LinkCrypto.devicePSK(paired.deviceKey)], advertise: false)
    let macID = self.macID
    real.onConnection = { c in
      let nonce = LinkCrypto.randomBytes(16)
      c.onFrame = { frame in
        guard case .hello(let hello) = frame.message else { return }
        if let proof = hello.proof {
          if LinkCrypto.verify(proof: proof, deviceKey: paired.deviceKey, nonce: nonce, deviceID: phoneID) {
            c.send(Frame(.ready(macID: macID, macName: "Real")))
          }
        } else {
          c.send(Frame(.challenge(nonce: nonce)))
        }
      }
    }
    for l in [fake, real] { try await start(l) }
    defer { fake.cancel(); real.cancel() }
    let phone = PhoneLink(deviceID: phoneID, deviceName: "iPhone")
    let session = try await phone.connect(
      to: paired, candidates: [fake, real].map { .hostPort(host: "127.0.0.1", port: $0.port!) })
    XCTAssertEqual(session.macName, "Real")
    session.close()
    // Only fake services: unverified, not "the Mac removed this iPhone".
    do {
      _ = try await phone.connect(to: paired, candidates: [.hostPort(host: "127.0.0.1", port: fake.port!)])
      XCTFail("connected to a fake service")
    } catch PhoneLinkError.unverified {
    } catch { XCTFail("unexpected \(error)") }
  }

  /// Idle connections without TLS from one address take at most two slots and go away after the timeout.
  func testIdleConnectionsAreLimitedPerHostAndTimedOut() async throws {
    let listener = try LinkListener(
      macID: macID, macName: "Mac", keys: ["dev.x": SymmetricKey(size: .bits256)], advertise: false)
    listener.limits = HandshakeLimits(maxPending: 6, perHost: 2, timeout: 1)
    try await start(listener)
    defer { listener.cancel() }
    let idle = (0..<8).map { _ in NWConnection(to: .hostPort(host: "127.0.0.1", port: listener.port!), using: .tcp) }
    idle.forEach { $0.start(queue: .global()) }
    defer { idle.forEach { $0.cancel() } }
    try await Task.sleep(nanoseconds: 500_000_000)
    XCTAssertLessThanOrEqual(listener.pendingHandshakes, 2)
    try await Task.sleep(nanoseconds: 1_500_000_000)
    XCTAssertEqual(listener.pendingHandshakes, 0)
  }

  func start(_ listener: LinkListener) async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      var done = false
      listener.onState = { state in
        guard !done else { return }
        if case .ready = state { done = true; c.resume() }
        if case .failed(let e) = state { done = true; c.resume(throwing: e) }
      }
      listener.start()
    }
  }
}
