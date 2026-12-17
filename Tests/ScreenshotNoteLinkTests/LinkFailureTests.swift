import CryptoKit
import Network
import XCTest
@testable import ScreenshotNoteLink

/// One rule for connection errors: what is final, and what means trying the next service with the same macID.
final class LinkFailureTests: XCTestCase {
  let macID = UUID()

  func testDispositionOfEveryLinkError() {
    // An answer from a Mac that passed TLS with the iPhone's key: final.
    XCTAssertEqual(PhoneLinkError.rejected(.notPaired).linkDisposition, .terminal)
    XCTAssertEqual(PhoneLinkError.rejected(.badProof).linkDisposition, .terminal)
    XCTAssertEqual(PhoneLinkError.outdated(.phoneApp).linkDisposition, .terminal)
    XCTAssertEqual((CancellationError() as Error).linkDisposition, .cancelled)
    // A TLS rejection does not say who rejected: another service, or a Mac that does not know this iPhone.
    XCTAssertEqual((NWError.tls(errSSLHandshakeFail) as Error).linkDisposition, .unverifiedTLS)
    XCTAssertEqual(PhoneLinkError.unverified.linkDisposition, .unverifiedTLS)
    // A service that does not finish the connection or answers nonsense does not stop the search for others.
    for error: Error in [
      PhoneLinkError.timeout, PhoneLinkError.closed, PhoneLinkError.unexpected("mac mismatch"),
      NWError.posix(.ECONNREFUSED), NWError.posix(.ECONNRESET), URLError(.badServerResponse),
    ] {
      XCTAssertEqual(error.linkDisposition, .tryNextCandidate, "\(error)")
    }
    XCTAssertTrue(LinkFailureDisposition.tryNextCandidate.triesNext && LinkFailureDisposition.unverifiedTLS.triesNext)
    XCTAssertFalse(LinkFailureDisposition.terminal.triesNext || LinkFailureDisposition.cancelled.triesNext)
  }

  /// A fake service without TLS that immediately sends a "iPhone not paired" frame must not end the search.
  /// The frame is not decoded because the client speaks TLS-PSK only. The test guards the transport: parameters
  /// without TLS would break it.
  func testSpoofedRejectionWithoutTLSDoesNotStopTheRealMac() async throws {
    let phoneID = UUID(), macID = self.macID
    let paired = PairedMac(macID: macID, macName: "Mac", deviceKey: LinkCrypto.randomBytes(32))
    let spoof = try RawSpoof(reply: FrameCodec.encode(Frame(.error(.notPaired))))
    defer { spoof.cancel() }
    let real = try await realMac(phoneID: phoneID, paired: paired)
    defer { real.cancel() }
    let phone = PhoneLink(deviceID: phoneID, deviceName: "iPhone")
    let session = try await phone.connect(
      to: paired,
      candidates: [
        .hostPort(host: "127.0.0.1", port: try await spoof.port()), .hostPort(host: "127.0.0.1", port: real.port!),
      ])
    XCTAssertEqual(session.macName, "Real")
    session.close()
  }

  /// A real Mac that removed this iPhone answers "not paired" after TLS: that applies right away and no other services
  /// are tried.
  func testRejectionFromTheVerifiedMacIsTerminal() async throws {
    let phoneID = UUID(), macID = self.macID
    let paired = PairedMac(macID: macID, macName: "Mac", deviceKey: LinkCrypto.randomBytes(32))
    let rejecting = try LinkListener(
      macID: macID, macName: "Rejecting",
      keys: [LinkCrypto.deviceIdentity(phoneID): LinkCrypto.devicePSK(paired.deviceKey)], advertise: false)
    rejecting.onConnection = { c in c.onFrame = { _ in c.send(Frame(.error(.notPaired))) } }
    try await start(rejecting)
    defer { rejecting.cancel() }
    let real = try await realMac(phoneID: phoneID, paired: paired)
    defer { real.cancel() }
    let phone = PhoneLink(deviceID: phoneID, deviceName: "iPhone")
    do {
      _ = try await phone.connect(
        to: paired, candidates: [rejecting, real].map { .hostPort(host: "127.0.0.1", port: $0.port!) })
      XCTFail("a verified rejection must not fall through to the next service")
    } catch PhoneLinkError.rejected(.notPaired) {
    } catch { XCTFail("unexpected \(error)") }
  }

  /// A fake service that accepts and closes the connection, and another with a foreign key: the real Mac is found even
  /// when last.
  /// Without a real Mac the error does not say "unverified", because not all services failed on TLS.
  func testClosingSpoofAndForeignKeyBothFallThrough() async throws {
    let phoneID = UUID(), macID = self.macID
    let paired = PairedMac(macID: macID, macName: "Mac", deviceKey: LinkCrypto.randomBytes(32))
    let closing = try RawSpoof(reply: nil)
    defer { closing.cancel() }
    let foreign = try LinkListener(
      macID: macID, macName: "Foreign", keys: [LinkCrypto.deviceIdentity(phoneID): SymmetricKey(size: .bits256)],
      advertise: false)
    try await start(foreign)
    defer { foreign.cancel() }
    let real = try await realMac(phoneID: phoneID, paired: paired)
    defer { real.cancel() }
    let phone = PhoneLink(deviceID: phoneID, deviceName: "iPhone")
    let closingPort = try await closing.port()
    let session = try await phone.connect(
      to: paired,
      candidates: [
        .hostPort(host: "127.0.0.1", port: closingPort), .hostPort(host: "127.0.0.1", port: foreign.port!),
        .hostPort(host: "127.0.0.1", port: real.port!),
      ])
    XCTAssertEqual(session.macName, "Real")
    session.close()
    do {
      _ = try await phone.connect(
        to: paired,
        candidates: [
          .hostPort(host: "127.0.0.1", port: closingPort), .hostPort(host: "127.0.0.1", port: foreign.port!),
        ])
      XCTFail("connected without the real Mac")
    } catch {
      XCTAssertNotEqual(error as? PhoneLinkError, .unverified)
      XCTAssertEqual(error.linkDisposition, .tryNextCandidate, "\(error)")
    }
  }

  /// Mixed failures: the last error of a service that did not reject TLS is returned, not a later TLS failure.
  func testMixedFailuresReportTheLastNonTLSError() async throws {
    let phoneID = UUID(), macID = self.macID
    let paired = PairedMac(macID: macID, macName: "Mac", deviceKey: LinkCrypto.randomBytes(32))
    // Knows the iPhone's key but reports another macID.
    let mismatch = try LinkListener(
      macID: UUID(), macName: "Other",
      keys: [LinkCrypto.deviceIdentity(phoneID): LinkCrypto.devicePSK(paired.deviceKey)], advertise: false)
    mismatch.onConnection = { c in
      let nonce = LinkCrypto.randomBytes(16)
      c.onFrame = { frame in
        guard case .hello(let hello) = frame.message else { return }
        c.send(Frame(hello.proof == nil ? .challenge(nonce: nonce) : .ready(macID: UUID(), macName: "Other")))
      }
    }
    try await start(mismatch)
    defer { mismatch.cancel() }
    let foreign = try LinkListener(
      macID: macID, macName: "Foreign", keys: [LinkCrypto.deviceIdentity(phoneID): SymmetricKey(size: .bits256)],
      advertise: false)
    try await start(foreign)
    defer { foreign.cancel() }
    let phone = PhoneLink(deviceID: phoneID, deviceName: "iPhone")
    do {
      _ = try await phone.connect(
        to: paired, candidates: [mismatch, foreign].map { .hostPort(host: "127.0.0.1", port: $0.port!) })
      XCTFail("connected without the real Mac")
    } catch PhoneLinkError.unexpected(let reason) {
      XCTAssertEqual(reason, "mac mismatch")
    } catch { XCTFail("unexpected \(error)") }
    do {
      _ = try await phone.connect(
        to: paired, candidates: [foreign].map { .hostPort(host: "127.0.0.1", port: $0.port!) })
      XCTFail("connected to a foreign key")
    } catch { XCTAssertEqual(error as? PhoneLinkError, .unverified, "only TLS failures: \(error)") }
    do {
      _ = try await phone.connect(to: paired, candidates: [])
      XCTFail("connected without candidates")
    } catch { XCTAssertEqual(error as? PhoneLinkError, .timeout) }
  }

  /// Pairing: a fake with the same macID (without TLS, or TLS with another secret) does not pass and the real Mac is
  /// found.
  /// Errors from fakes are `triesNext`, so the app skips them and does not use up the invite.
  func testPairingSkipsSpoofedServicesWithTheSameMacID() async throws {
    let macID = self.macID
    let invite = PairingInvite(macID: macID, macName: "Mac")
    let closing = try RawSpoof(reply: nil)
    defer { closing.cancel() }
    let otherSecret = PairingInvite(inviteID: invite.inviteID, macID: macID, macName: "Spoof")
    let foreign = try LinkListener(
      macID: macID, macName: "Spoof", keys: [otherSecret.pskIdentity: otherSecret.psk], advertise: false)
    try await start(foreign)
    defer { foreign.cancel() }
    let real = try LinkListener(macID: macID, macName: "Real", keys: [invite.pskIdentity: invite.psk], advertise: false)
    real.onConnection = { c in
      c.onFrame = { frame in
        switch frame.message {
        case .pairRequest:
          c.send(
            Frame(
              .pairChallenge(
                macNonce: LinkCrypto.randomBytes(16),
                macKey: Curve25519.KeyAgreement.PrivateKey().publicKey.rawRepresentation)))
          c.send(Frame(.pairAccepted(PairAccepted(macID: macID, macName: "Real"))))
        case .pairConfirmed: c.send(Frame(.pairFinished))
        default: break
        }
      }
    }
    try await start(real)
    defer { real.cancel() }
    let phone = PhoneLink(deviceID: UUID(), deviceName: "iPhone")
    var codes = 0
    let closingPort = try await closing.port()
    for endpoint: NWEndpoint in [
      .hostPort(host: "127.0.0.1", port: closingPort), .hostPort(host: "127.0.0.1", port: foreign.port!),
    ] {
      do {
        _ = try await phone.pair(invite: invite, endpoint: endpoint) { _ in
          codes += 1; return true
        }
        XCTFail("paired with a spoof")
      } catch { XCTAssertTrue(error.linkDisposition.triesNext, "\(error)") }
    }
    XCTAssertEqual(codes, 0, "a spoof never gets as far as the code")
    let mac = try await phone.pair(invite: invite, endpoint: .hostPort(host: "127.0.0.1", port: real.port!)) { _ in true
    }
    XCTAssertEqual(mac.macName, "Real")
  }

  func testTimingContract() {
    XCTAssertEqual(LinkTiming.pairDiscoveryTimeout, 15)
    // The Mac derives its budgets from these values; the iPhone uses them directly.
    XCTAssertEqual(LinkTiming.requestTimeout, 15)
    XCTAssertEqual(LinkTiming.captureTimeout, 20)
    XCTAssertEqual(LinkTiming.batchEndTimeout, 120)
    XCTAssertEqual(LinkTiming.pairConfirmTimeout, 120)
    XCTAssertEqual(LinkTiming.remoteSeriesLifetime, 30 * 60)
    // The iPhone forgets a series before the Mac drops it, so it does not continue one that no longer exists.
    XCTAssertLessThan(LinkTiming.phoneSeriesLifetime, LinkTiming.remoteSeriesLifetime)
    XCTAssertGreaterThan(LinkTiming.pairConfirmGuard, LinkTiming.pairConfirmTimeout)
  }

  // MARK: Helpers

  func realMac(phoneID: UUID, paired: PairedMac) async throws -> LinkListener {
    let real = try LinkListener(
      macID: paired.macID, macName: "Real",
      keys: [LinkCrypto.deviceIdentity(phoneID): LinkCrypto.devicePSK(paired.deviceKey)], advertise: false)
    let macID = paired.macID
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
    try await start(real)
    return real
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

/// Bare TCP listener without TLS: sends prepared bytes (or nothing) and closes the connection.
final class RawSpoof: @unchecked Sendable {
  let listener: NWListener
  let reply: Data?
  private let queue = DispatchQueue(label: "raw-spoof")

  init(reply: Data?) throws {
    self.reply = reply
    listener = try NWListener(using: .tcp, on: .any)
    listener.newConnectionHandler = { [reply, queue] connection in
      connection.start(queue: queue)
      if let reply {
        connection.send(content: reply, completion: .contentProcessed { _ in connection.cancel() })
      } else {
        connection.cancel()
      }
    }
  }

  func port() async throws -> NWEndpoint.Port {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<NWEndpoint.Port, Error>) in
      var done = false
      listener.stateUpdateHandler = { [listener] state in
        guard !done else { return }
        if case .ready = state, let port = listener.port { done = true; c.resume(returning: port) }
        if case .failed(let e) = state { done = true; c.resume(throwing: e) }
      }
      listener.start(queue: queue)
    }
  }

  func cancel() { listener.cancel() }
}
