import XCTest
@testable import ScreenshotNoteLink

final class FramingTests: XCTestCase {
  func testRoundTripAcrossArbitrarySplits() throws {
    let frames = [
      Frame(.listDisplays),
      Frame(.chunk(ChunkHeader(batchID: UUID(), itemID: "A/L0/001", offset: 4096)), body: Data((0..<5000).map { UInt8($0 % 251) })),
      Frame(.batchEnd(batchID: UUID())),
    ]
    var wire = Data()
    for f in frames { wire.append(try FrameCodec.encode(f)) }
    for step in [1, 3, 7, 64, wire.count] {
      var decoder = FrameDecoder()
      var out: [Frame] = []
      var i = 0
      while i < wire.count {
        out += try decoder.feed(wire.subdata(in: i..<min(i + step, wire.count)))
        i += step
      }
      XCTAssertEqual(out, frames, "step \(step)")
    }
  }

  func testRejectsOversizedBody() {
    var decoder = FrameDecoder()
    var bad = Data([0, 0, 0, 2])
    bad.append(contentsOf: [0xff, 0xff, 0xff, 0xff])
    XCTAssertThrowsError(try decoder.feed(bad)) { XCTAssertEqual($0 as? FramingError, .bodyTooLarge(Int(UInt32.max))) }
  }

  func testRejectsMalformedHeader() {
    var decoder = FrameDecoder()
    var bad = Data([0, 0, 0, 2, 0, 0, 0, 0])
    bad.append(Data("{}".utf8))
    XCTAssertThrowsError(try decoder.feed(bad)) { XCTAssertEqual($0 as? FramingError, .malformedMessage) }
  }
}

final class PairingTests: XCTestCase {
  func testInviteURLRoundTrip() {
    let invite = PairingInvite(macID: UUID(), macName: "MacBook Pro & spol.", expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let parsed = PairingInvite(url: invite.url)
    XCTAssertEqual(parsed, invite)
  }

  func testInviteRejectsForeignOrBrokenURL() {
    XCTAssertNil(PairingInvite(url: URL(string: "https://example.com/pair?v=1")!))
    var c = URLComponents(url: PairingInvite(macID: UUID(), macName: "M").url, resolvingAgainstBaseURL: false)!
    c.queryItems = c.queryItems!.map { $0.name == "s" ? URLQueryItem(name: "s", value: "abc") : $0 }
    XCTAssertNil(PairingInvite(url: c.url!))
  }

  func testInviteExpiry() {
    let invite = PairingInvite(macID: UUID(), macName: "M", expiresAt: Date(timeIntervalSince1970: 100))
    XCTAssertFalse(invite.isExpired(at: Date(timeIntervalSince1970: 99)))
    XCTAssertTrue(invite.isExpired(at: Date(timeIntervalSince1970: 100)))
  }

  func testVerificationCodeMatchesOnBothSidesAndDiffersPerPhone() {
    let secret = LinkCrypto.randomBytes(32)
    let mac = LinkCrypto.randomBytes(16)
    let phone = LinkCrypto.randomBytes(16)
    let other = LinkCrypto.randomBytes(16)
    let a = LinkCrypto.verificationCode(secret: secret, phoneNonce: phone, macNonce: mac)
    XCTAssertEqual(a, LinkCrypto.verificationCode(secret: secret, phoneNonce: phone, macNonce: mac))
    XCTAssertNotEqual(a, LinkCrypto.verificationCode(secret: secret, phoneNonce: other, macNonce: mac))
    XCTAssertEqual(a.count, 7)
  }

  func testProof() {
    let key = LinkCrypto.randomBytes(32)
    let nonce = LinkCrypto.randomBytes(16)
    let id = UUID()
    let proof = LinkCrypto.proof(deviceKey: key, nonce: nonce, deviceID: id)
    XCTAssertTrue(LinkCrypto.verify(proof: proof, deviceKey: key, nonce: nonce, deviceID: id))
    XCTAssertFalse(LinkCrypto.verify(proof: proof, deviceKey: key, nonce: nonce, deviceID: UUID()))
    XCTAssertFalse(LinkCrypto.verify(proof: proof, deviceKey: LinkCrypto.randomBytes(32), nonce: nonce, deviceID: id))
  }
}

final class DeliveryTests: XCTestCase {
  let folder = UUID()
  let sub = UUID()
  let fixed = UUID()

  func library(_ sessions: [DeliveryLibrary.Session], folders: Set<UUID>? = nil, subs: [UUID: UUID]? = nil) -> DeliveryLibrary {
    DeliveryLibrary(sessions: sessions, liveFolders: folders ?? [folder], liveSubfolders: subs ?? [sub: folder])
  }

  func resolve(_ ref: SessionRef, _ lib: DeliveryLibrary) -> DeliveryDecision {
    DeliveryResolver.resolve(ref, in: lib, newID: { self.fixed })
  }

  func testExistingSessionAppendsEvenIfMovedOrRenamed() {
    let id = UUID()
    let lib = library([.init(id: id, title: "Přejmenovaná", folderID: folder)])
    XCTAssertEqual(resolve(.existing(id: id), lib), .append(sessionID: id, notices: []))
  }

  func testUnknownSessionIsRejected() {
    XCTAssertEqual(resolve(.existing(id: UUID()), library([])), .reject(.unknownSession))
  }

  func testTrashedSessionGetsNewSessionWithSameTitle() {
    let id = UUID()
    let lib = library([.init(id: id, title: "Košík", folderID: folder, subfolderID: sub, trashed: true)])
    XCTAssertEqual(resolve(.existing(id: id), lib), .create(sessionID: fixed, title: "Košík", folderID: folder, subfolderID: sub, notices: [.sessionWasTrashed]))
  }

  func testTrashedSessionInDeletedFolderGoesToRoot() {
    let id = UUID()
    let lib = library([.init(id: id, title: "Košík", folderID: folder, trashed: true)], folders: [])
    XCTAssertEqual(resolve(.existing(id: id), lib), .create(sessionID: fixed, title: "Košík", folderID: nil, subfolderID: nil, notices: [.sessionWasTrashed, .folderMissing]))
  }

  func testReadOnlySessionIsRejected() {
    let id = UUID()
    XCTAssertEqual(resolve(.existing(id: id), library([.init(id: id, title: "T", writable: false)])), .reject(.noAccess))
  }

  func testNewSessionIsCreatedWithPhoneID() {
    let id = UUID()
    XCTAssertEqual(resolve(.new(id: id, title: "Test", folderID: folder, subfolderID: sub), library([])),
                   .create(sessionID: id, title: "Test", folderID: folder, subfolderID: sub, notices: []))
  }

  func testNewSessionWithSameTitleAsExistingIsNotMerged() {
    let id = UUID()
    let lib = library([.init(id: UUID(), title: "Test", folderID: folder)])
    XCTAssertEqual(resolve(.new(id: id, title: "Test", folderID: folder, subfolderID: nil), lib),
                   .create(sessionID: id, title: "Test", folderID: folder, subfolderID: nil, notices: []))
  }

  func testRetriedNewSessionAppends() {
    let id = UUID()
    let lib = library([.init(id: id, title: "Test", folderID: folder)])
    XCTAssertEqual(resolve(.new(id: id, title: "Test", folderID: folder, subfolderID: nil), lib), .append(sessionID: id, notices: []))
  }

  func testNewSessionInMissingSubfolderFallsBackToFolder() {
    let id = UUID()
    XCTAssertEqual(resolve(.new(id: id, title: "T", folderID: folder, subfolderID: UUID()), library([])),
                   .create(sessionID: id, title: "T", folderID: folder, subfolderID: nil, notices: [.subfolderMissing]))
  }

  func testNewSessionInMissingFolderGoesToRoot() {
    let id = UUID()
    XCTAssertEqual(resolve(.new(id: id, title: "T", folderID: UUID(), subfolderID: nil), library([])),
                   .create(sessionID: id, title: "T", folderID: nil, subfolderID: nil, notices: [.folderMissing]))
  }

  func testDeduplicator() {
    let item = ItemHeader(id: "X/L0/001", kind: .screenshot, createdAt: Date(), byteCount: 3, sha256: Data([1]), fileExtension: "png")
    var edited = item
    edited.sha256 = Data([2])
    var d = ItemDeduplicator()
    XCTAssertTrue(d.admit(item))
    XCTAssertFalse(d.admit(item))
    XCTAssertTrue(d.admit(edited))
  }

  func testThrottle() {
    var t = CaptureThrottle()
    let t0 = Date(timeIntervalSince1970: 1000)
    XCTAssertTrue(t.allow(at: t0))
    XCTAssertFalse(t.allow(at: t0.addingTimeInterval(0.1)))
    XCTAssertFalse(t.allow(at: t0.addingTimeInterval(0.249)))
    XCTAssertTrue(t.allow(at: t0.addingTimeInterval(0.25)))
  }
}
