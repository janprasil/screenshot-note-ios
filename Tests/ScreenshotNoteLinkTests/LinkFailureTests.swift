import CryptoKit
import Network
import XCTest
@testable import ScreenshotNoteLink

/// Jedno pravidlo pro chyby spojení: co je konečné, co znamená zkusit další službu se stejným macID.
final class LinkFailureTests: XCTestCase {
  let macID = UUID()

  func testDispositionOfEveryLinkError() {
    // Odpověď od Macu, který prošel TLS s klíčem iPhonu: konečná.
    XCTAssertEqual(PhoneLinkError.rejected(.notPaired).linkDisposition, .terminal)
    XCTAssertEqual(PhoneLinkError.rejected(.badProof).linkDisposition, .terminal)
    XCTAssertEqual(PhoneLinkError.outdated(.phoneApp).linkDisposition, .terminal)
    XCTAssertEqual((CancellationError() as Error).linkDisposition, .cancelled)
    // TLS odmítnutí neříká, kdo odmítl: cizí služba, nebo Mac, který iPhone nezná.
    XCTAssertEqual((NWError.tls(errSSLHandshakeFail) as Error).linkDisposition, .unverifiedTLS)
    XCTAssertEqual(PhoneLinkError.unverified.linkDisposition, .unverifiedTLS)
    // Služba, která spojení nedokončí nebo odpoví nesmyslem, nezastaví hledání dalších.
    for error: Error in [
      PhoneLinkError.timeout, PhoneLinkError.closed, PhoneLinkError.unexpected("mac mismatch"),
      NWError.posix(.ECONNREFUSED), NWError.posix(.ECONNRESET), URLError(.badServerResponse),
    ] {
      XCTAssertEqual(error.linkDisposition, .tryNextCandidate, "\(error)")
    }
    XCTAssertTrue(LinkFailureDisposition.tryNextCandidate.triesNext && LinkFailureDisposition.unverifiedTLS.triesNext)
    XCTAssertFalse(LinkFailureDisposition.terminal.triesNext || LinkFailureDisposition.cancelled.triesNext)
  }

  /// Podvržená služba bez TLS, která hned pošle rámec „iPhone není spárovaný“, nesmí ukončit hledání.
  /// Rámec se nedekóduje, protože klient mluví jen TLS-PSK. Test hlídá transport: parametry bez TLS by ho shodily.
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

  /// Skutečný Mac, který iPhone odebral, odpoví po TLS „není spárovaný“: to platí hned a další služby se nezkouší.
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

  /// Podvržená služba, která spojení přijme a zavře, a jiná s cizím klíčem: skutečný Mac se najde i jako poslední.
  /// Bez skutečného Macu chyba neříká „neověřeno“, protože ne všechny služby selhaly na TLS.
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

  /// Smíšená selhání: vrátí se poslední chyba služby, která TLS neodmítla, ne pozdější selhání TLS.
  func testMixedFailuresReportTheLastNonTLSError() async throws {
    let phoneID = UUID(), macID = self.macID
    let paired = PairedMac(macID: macID, macName: "Mac", deviceKey: LinkCrypto.randomBytes(32))
    // Zná klíč iPhonu, ale hlásí jiné macID.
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

  /// Párování: podvrh se stejným macID (bez TLS, nebo TLS s jiným tajemstvím) neprojde a skutečný Mac se najde.
  /// Chyby podvrhů jsou `triesNext`, takže je appka přeskočí a pozvánku nespotřebuje.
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
    // Mac odvozuje své rozpočty z těchto hodnot; iPhone je používá přímo.
    XCTAssertEqual(LinkTiming.requestTimeout, 15)
    XCTAssertEqual(LinkTiming.captureTimeout, 20)
    XCTAssertEqual(LinkTiming.batchEndTimeout, 120)
    XCTAssertEqual(LinkTiming.pairConfirmTimeout, 120)
    XCTAssertEqual(LinkTiming.remoteSeriesLifetime, 30 * 60)
    // iPhone zapomene sérii dřív, než ji Mac zahodí, aby nenavazoval na neexistující.
    XCTAssertLessThan(LinkTiming.phoneSeriesLifetime, LinkTiming.remoteSeriesLifetime)
    XCTAssertGreaterThan(LinkTiming.pairConfirmGuard, LinkTiming.pairConfirmTimeout)
  }

  // MARK: Pomocníci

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

/// Holý TCP listener bez TLS: pošle připravené bajty (nebo nic) a spojení zavře.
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
