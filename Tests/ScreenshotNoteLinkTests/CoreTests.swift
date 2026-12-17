import CryptoKit
import XCTest
@testable import ScreenshotNoteLink

final class FramingTests: XCTestCase {
  func testRoundTripAcrossArbitrarySplits() throws {
    let frames = [
      Frame(.listDisplays),
      Frame(
        .chunk(ChunkHeader(batchID: UUID(), itemID: "A/L0/001", offset: 4096)),
        body: Data((0..<5000).map { UInt8($0 % 251) })),
      Frame(.batchEnd(batchID: UUID())),
      Frame(.pairConfirmed),
      Frame(.pairFinished),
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

  func testBodyOnlyOnChunks() throws {
    XCTAssertThrowsError(try FrameCodec.encode(Frame(.listDisplays, body: Data([1])))) {
      XCTAssertEqual($0 as? FramingError, .unexpectedBody)
    }
    let header = try JSONEncoder().encode(LinkMessage.listDisplays)
    var wire = Data([0, 0, 0, UInt8(header.count), 0, 0, 0, 1])
    wire.append(header)
    wire.append(1)
    var decoder = FrameDecoder()
    XCTAssertThrowsError(try decoder.feed(wire)) { XCTAssertEqual($0 as? FramingError, .unexpectedBody) }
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
    let invite = PairingInvite(
      macID: UUID(), macName: "MacBook Pro & spol.", expiresAt: Date(timeIntervalSince1970: 1_800_000_000))
    let parsed = PairingInvite(url: invite.url)
    XCTAssertEqual(parsed, invite)
  }

  func testInviteRejectsForeignOrBrokenURL() {
    XCTAssertNil(PairingInvite(url: URL(string: "https://example.com/pair?v=1")!))
    for url in [PairingInvite(macID: UUID(), macName: "M").url, PairingInvite(macID: UUID(), macName: "M").legacyURL] {
      let broken = url.absoluteString.replacingOccurrences(
        of: #"s=[A-Za-z0-9_-]+"#, with: "s=abc", options: .regularExpression)
      XCTAssertNil(PairingInvite(url: URL(string: broken)!))
    }
  }

  func testInviteExpiry() {
    let invite = PairingInvite(macID: UUID(), macName: "M", expiresAt: Date(timeIntervalSince1970: 100))
    XCTAssertFalse(invite.isExpired(at: Date(timeIntervalSince1970: 99)))
    XCTAssertTrue(invite.isExpired(at: Date(timeIntervalSince1970: 100)))
  }

  func testVerificationCodeMatchesOnBothSidesAndDiffersPerPhoneOrKey() {
    let secret = LinkCrypto.randomBytes(32)
    let mac = LinkCrypto.randomBytes(16)
    let phone = LinkCrypto.randomBytes(16)
    let other = LinkCrypto.randomBytes(16)
    let pk = LinkCrypto.randomBytes(32), mk = LinkCrypto.randomBytes(32)
    let a = LinkCrypto.verificationCode(secret: secret, phoneNonce: phone, macNonce: mac, phoneKey: pk, macKey: mk)
    XCTAssertEqual(
      a, LinkCrypto.verificationCode(secret: secret, phoneNonce: phone, macNonce: mac, phoneKey: pk, macKey: mk))
    XCTAssertNotEqual(
      a, LinkCrypto.verificationCode(secret: secret, phoneNonce: other, macNonce: mac, phoneKey: pk, macKey: mk))
    XCTAssertNotEqual(
      a,
      LinkCrypto.verificationCode(
        secret: secret, phoneNonce: phone, macNonce: mac, phoneKey: LinkCrypto.randomBytes(32), macKey: mk))
    XCTAssertEqual(a.count, 7)
  }

  func testDeviceKeyAgreesOnBothSidesAndDependsOnSecret() throws {
    let secret = LinkCrypto.randomBytes(32)
    let phone = Curve25519.KeyAgreement.PrivateKey(), mac = Curve25519.KeyAgreement.PrivateKey()
    let pk = phone.publicKey.rawRepresentation, mk = mac.publicKey.rawRepresentation
    let onPhone = try LinkCrypto.deviceKey(privateKey: phone, peerKey: mk, secret: secret, phoneKey: pk, macKey: mk)
    let onMac = try LinkCrypto.deviceKey(privateKey: mac, peerKey: pk, secret: secret, phoneKey: pk, macKey: mk)
    XCTAssertEqual(onPhone, onMac)
    XCTAssertEqual(onPhone.count, 32)
    XCTAssertNotEqual(
      onPhone,
      try LinkCrypto.deviceKey(
        privateKey: phone, peerKey: mk, secret: LinkCrypto.randomBytes(32), phoneKey: pk, macKey: mk))
  }

  func testBatchHeaderValidation() {
    let ok = ItemHeader(
      id: "A/L0/001", kind: .screenshot, createdAt: Date(), byteCount: 10, sha256: Data(count: 32), fileExtension: "PNG"
    )
    XCTAssertTrue(BatchHeader(batchID: UUID(), target: .existing(id: UUID().uuidString), items: [ok]).isValid)
    var ext = ok, size = ok, hash = ok, id = ok
    ext.fileExtension = "../x"
    size.byteCount = -1
    hash.sha256 = Data(count: 3)
    id.id = ""
    for broken in [ext, size, hash, id] {
      XCTAssertFalse(BatchHeader(batchID: UUID(), target: .existing(id: UUID().uuidString), items: [broken]).isValid)
    }
    XCTAssertFalse(BatchHeader(batchID: UUID(), target: .existing(id: UUID().uuidString), items: [ok, ok]).isValid)
    // A new session must have a UUID, not a path.
    XCTAssertFalse(
      BatchHeader(batchID: UUID(), target: .new(id: "../x", title: "T", folderID: nil, subfolderID: nil), items: [ok])
        .isValid)
    XCTAssertTrue(BatchHeader(batchID: UUID(), target: .existing(id: "default"), items: [ok]).isValid)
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
  let folder = UUID().uuidString
  let sub = UUID().uuidString
  let fixed = UUID().uuidString

  func library(
    _ sessions: [DeliveryLibrary.Session], folders: Set<LibraryID>? = nil, subs: [LibraryID: LibraryID]? = nil
  ) -> DeliveryLibrary {
    DeliveryLibrary(sessions: sessions, liveFolders: folders ?? [folder], liveSubfolders: subs ?? [sub: folder])
  }

  func resolve(_ ref: SessionRef, _ lib: DeliveryLibrary) -> DeliveryDecision {
    DeliveryResolver.resolve(ref, in: lib, newID: { self.fixed })
  }

  func testExistingSessionAppendsEvenIfMovedOrRenamed() {
    let id = UUID().uuidString
    let lib = library([.init(id: id, title: "Přejmenovaná", folderID: folder)])
    XCTAssertEqual(resolve(.existing(id: id), lib), .append(sessionID: id, notices: []))
  }

  func testUnknownSessionIsRejected() {
    XCTAssertEqual(resolve(.existing(id: UUID().uuidString), library([])), .reject(.unknownSession))
  }

  func testTrashedSessionGetsNewSessionWithSameTitle() {
    let id = UUID().uuidString
    let lib = library([.init(id: id, title: "Košík", folderID: folder, subfolderID: sub, trashed: true)])
    XCTAssertEqual(
      resolve(.existing(id: id), lib),
      .create(sessionID: fixed, title: "Košík", folderID: folder, subfolderID: sub, notices: [.sessionWasTrashed]))
  }

  func testTrashedSessionInDeletedFolderGoesToRoot() {
    let id = UUID().uuidString
    let lib = library([.init(id: id, title: "Košík", folderID: folder, trashed: true)], folders: [])
    XCTAssertEqual(
      resolve(.existing(id: id), lib),
      .create(
        sessionID: fixed, title: "Košík", folderID: nil, subfolderID: nil,
        notices: [.sessionWasTrashed, .folderMissing]))
  }

  func testSecondBatchToTrashedSessionReusesReplacement() {
    let id = UUID().uuidString, replacement = UUID().uuidString
    let lib = DeliveryLibrary(
      sessions: [.init(id: id, title: "Košík", trashed: true), .init(id: replacement, title: "Košík")],
      liveFolders: [], liveSubfolders: [:], replacements: [id: replacement])
    XCTAssertEqual(resolve(.existing(id: id), lib), .append(sessionID: replacement, notices: [.sessionWasTrashed]))
  }

  func testNewSessionInReadOnlyFolderIsRejected() {
    let lib = DeliveryLibrary(sessions: [], liveFolders: [folder], liveSubfolders: [:], readOnlyFolders: [folder])
    XCTAssertEqual(
      resolve(.new(id: UUID().uuidString, title: "T", folderID: folder, subfolderID: nil), lib), .reject(.noAccess))
  }

  func testFolderInfoDecodesKind() throws {
    let f = FolderInfo(id: UUID().uuidString, name: "QA", kind: .team, ownerName: "Tým QA", writable: false)
    XCTAssertEqual(try JSONDecoder().decode(FolderInfo.self, from: JSONEncoder().encode(f)), f)
  }

  func testReadOnlySessionIsRejected() {
    let id = UUID().uuidString
    XCTAssertEqual(
      resolve(.existing(id: id), library([.init(id: id, title: "T", writable: false)])), .reject(.noAccess))
  }

  func testNewSessionIsCreatedWithPhoneID() {
    let id = UUID().uuidString
    XCTAssertEqual(
      resolve(.new(id: id, title: "Test", folderID: folder, subfolderID: sub), library([])),
      .create(sessionID: id, title: "Test", folderID: folder, subfolderID: sub, notices: []))
  }

  func testNewSessionWithSameTitleAsExistingIsNotMerged() {
    let id = UUID().uuidString
    let lib = library([.init(id: UUID().uuidString, title: "Test", folderID: folder)])
    XCTAssertEqual(
      resolve(.new(id: id, title: "Test", folderID: folder, subfolderID: nil), lib),
      .create(sessionID: id, title: "Test", folderID: folder, subfolderID: nil, notices: []))
  }

  func testRetriedNewSessionAppends() {
    let id = UUID().uuidString
    let lib = library([.init(id: id, title: "Test", folderID: folder)])
    XCTAssertEqual(
      resolve(.new(id: id, title: "Test", folderID: folder, subfolderID: nil), lib), .append(sessionID: id, notices: [])
    )
  }

  func testNewSessionInMissingSubfolderFallsBackToFolder() {
    let id = UUID().uuidString
    XCTAssertEqual(
      resolve(.new(id: id, title: "T", folderID: folder, subfolderID: UUID().uuidString), library([])),
      .create(sessionID: id, title: "T", folderID: folder, subfolderID: nil, notices: [.subfolderMissing]))
  }

  func testNewSessionInMissingFolderGoesToRoot() {
    let id = UUID().uuidString
    XCTAssertEqual(
      resolve(.new(id: id, title: "T", folderID: UUID().uuidString, subfolderID: nil), library([])),
      .create(sessionID: id, title: "T", folderID: nil, subfolderID: nil, notices: [.folderMissing]))
  }

  func testDeduplicator() {
    let item = ItemHeader(
      id: "X/L0/001", kind: .screenshot, createdAt: Date(), byteCount: 3, sha256: Data([1]), fileExtension: "png")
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
