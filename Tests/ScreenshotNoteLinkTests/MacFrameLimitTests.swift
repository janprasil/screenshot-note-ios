import CryptoKit
import ImageIO
import Network
import XCTest
@testable import ScreenshotNoteLink

/// Falešný Mac: projde ověřením iPhonu a pak pošle, co test chce.
final class MacFrameLimitTests: XCTestCase {
  func fakeMac(deviceID: UUID, deviceKey: Data, macID: UUID, afterReady: @escaping (LinkConnection) -> Void, closed: XCTestExpectation) throws -> (LinkListener, NWEndpoint.Port) {
    let listener = try LinkListener(macID: macID, macName: "Fake Mac", keys: [LinkCrypto.deviceIdentity(deviceID): LinkCrypto.devicePSK(deviceKey)], advertise: false)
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

  /// iPhone chunk nikdy nepřijímá; nevyžádaná data od Macu spojení ukončí.
  func testUnsolicitedChunksFromMacCloseTheSession() async throws {
    let deviceID = UUID(), macID = UUID(), deviceKey = LinkCrypto.randomBytes(32)
    let closed = expectation(description: "phone closed the connection")
    closed.assertForOverFulfill = false
    let (listener, port) = try fakeMac(deviceID: deviceID, deviceKey: deviceKey, macID: macID, afterReady: { c in
      let body = Data(count: 4 << 20)
      for _ in 0..<8 { c.send(Frame(.chunk(ChunkHeader(batchID: UUID(), itemID: "x", offset: 0)), body: body)) }
    }, closed: closed)
    defer { listener.cancel() }
    let phone = PhoneLink(deviceID: deviceID, deviceName: "Test iPhone")
    let session = try await phone.connect(to: PairedMac(macID: macID, macName: "Fake Mac", deviceKey: deviceKey), endpoint: .hostPort(host: "127.0.0.1", port: port))
    defer { session.close() }
    await fulfillment(of: [closed], timeout: 10)
  }

  func testThumbnailsAreSmallPngOrJpegAndDecodedDownscaled() throws {
    func png(side: Int) throws -> Data {
      let ctx = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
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
    // TIFF projde ImageIO, ale náhled ho nepřijme.
    let tiff = NSMutableData()
    let ctx = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let dest = try XCTUnwrap(CGImageDestinationCreateWithData(tiff, "public.tiff" as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    XCTAssertNil(LinkThumbnail.image(tiff as Data))
  }
}
