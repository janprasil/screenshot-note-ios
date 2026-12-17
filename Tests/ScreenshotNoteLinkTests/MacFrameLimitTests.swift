import CryptoKit
import ImageIO
import Network
import XCTest
@testable import ScreenshotNoteLink

/// Fake Mac: passes the iPhone's verification and then sends whatever the test wants.
final class MacFrameLimitTests: XCTestCase {
  func fakeMac(
    deviceID: UUID, deviceKey: Data, macID: UUID, afterReady: @escaping (LinkConnection) -> Void,
    closed: XCTestExpectation
  ) throws -> (LinkListener, NWEndpoint.Port) {
    let listener = try LinkListener(
      macID: macID, macName: "Fake Mac", keys: [LinkCrypto.deviceIdentity(deviceID): LinkCrypto.devicePSK(deviceKey)],
      advertise: false)
    let ready = expectation(description: "listener ready")
    listener.onState = { if case .ready = $0 { ready.fulfill() } }
    listener.onConnection = { c in
      c.onClose = { _ in closed.fulfill() }
      c.onFrame = { frame in
        guard case .hello(let hello) = frame.message else { return }
        if hello.proof == nil {
          c.send(Frame(.challenge(nonce: LinkCrypto.randomBytes(32))))
        } else {
          c.send(Frame(.ready(macID: macID, macName: "Fake Mac")))
          afterReady(c)
        }
      }
    }
    listener.start()
    wait(for: [ready], timeout: 5)
    return (listener, try XCTUnwrap(listener.port))
  }

  /// The iPhone never accepts a chunk; unsolicited data from the Mac ends the connection.
  func testUnsolicitedChunksFromMacCloseTheSession() async throws {
    let deviceID = UUID(), macID = UUID(), deviceKey = LinkCrypto.randomBytes(32)
    let closed = expectation(description: "phone closed the connection")
    closed.assertForOverFulfill = false
    let (listener, port) = try fakeMac(
      deviceID: deviceID, deviceKey: deviceKey, macID: macID,
      afterReady: { c in
        let body = Data(count: 4 << 20)
        for _ in 0..<8 { c.send(Frame(.chunk(ChunkHeader(batchID: UUID(), itemID: "x", offset: 0)), body: body)) }
      }, closed: closed)
    defer { listener.cancel() }
    let phone = PhoneLink(deviceID: deviceID, deviceName: "Test iPhone")
    let session = try await phone.connect(
      to: PairedMac(macID: macID, macName: "Fake Mac", deviceKey: deviceKey),
      endpoint: .hostPort(host: "127.0.0.1", port: port))
    defer { session.close() }
    await fulfillment(of: [closed], timeout: 10)
  }

  func testThumbnailsAreSmallPngOrJpegAndDecodedDownscaled() throws {
    func png(side: Int) throws -> Data {
      let ctx = try XCTUnwrap(
        CGContext(
          data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      let image = try XCTUnwrap(ctx.makeImage())
      let out = NSMutableData()
      let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil))
      CGImageDestinationAddImage(dest, image, nil)
      XCTAssertTrue(CGImageDestinationFinalize(dest))
      return out as Data
    }
    let big = try png(side: 2000)
    XCTAssertLessThanOrEqual(big.count, LinkThumbnail.maxBytes)
    let decoded = try XCTUnwrap(LinkThumbnail.image(big))
    XCTAssertLessThanOrEqual(max(decoded.width, decoded.height), LinkThumbnail.maxPixels)
    XCTAssertNil(LinkThumbnail.image(Data(count: LinkThumbnail.maxBytes + 1)))
    XCTAssertNil(LinkThumbnail.image(Data("GIF89a".utf8) + Data(count: 64)))
    // TIFF passes ImageIO, but the preview does not accept it.
    let tiff = NSMutableData()
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let dest = try XCTUnwrap(CGImageDestinationCreateWithData(tiff, "public.tiff" as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    XCTAssertNil(LinkThumbnail.image(tiff as Data))
    // A small file with huge dimensions is not decoded.
    let gray = try XCTUnwrap(
      CGContext(
        data: nil, width: 5000, height: 5000, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    let bomb = NSMutableData()
    let bombDest = try XCTUnwrap(CGImageDestinationCreateWithData(bomb, "public.png" as CFString, 1, nil))
    CGImageDestinationAddImage(bombDest, try XCTUnwrap(gray.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(bombDest))
    XCTAssertLessThanOrEqual(bomb.length, LinkThumbnail.maxBytes)
    XCTAssertNil(LinkThumbnail.image(bomb as Data))
  }

  func testInboxDropsByWireSizeAndAgeAndReleasesEachFrameOnce() {
    let inbox = Inbox()
    let released = Box()
    inbox.released = { size in released.add(size) }
    let start = Date()
    // Small body, big header: the wire size counts.
    for i in 0..<12 { inbox.push(Frame(.listDisplays), size: 1 << 20, now: start.addingTimeInterval(Double(i))) }
    XCTAssertEqual(released.total, 4 << 20)
    // An old unclaimed answer goes away after a minute.
    inbox.push(Frame(.listDisplays), size: 10, now: start.addingTimeInterval(200))
    XCTAssertEqual(released.total, 12 << 20)
    XCTAssertLessThanOrEqual(Inbox.maxPendingBytes + FrameCodec.maxHeader + FrameCodec.maxBody, Inbox.receiveBudget)
  }
}

private final class Box: @unchecked Sendable {
  private let lock = NSLock()
  private var sum = 0
  func add(_ n: Int) { lock.lock(); sum += n; lock.unlock() }
  var total: Int { lock.lock(); defer { lock.unlock() }; return sum }
}
