import CryptoKit
import Network
import XCTest
@testable import ScreenshotNoteLink

/// Real TLS connection over loopback, without Bonjour.
final class TransportTests: XCTestCase {
  func startListener(keys: [String: SymmetricKey], onFrame: @escaping (LinkConnection, Frame) -> Void) throws -> (
    LinkListener, NWEndpoint.Port
  ) {
    let listener = try LinkListener(macID: UUID(), macName: "Test", keys: keys, advertise: false)
    let ready = expectation(description: "listener ready")
    listener.onState = { if case .ready = $0 { ready.fulfill() } }
    listener.onConnection = { c in c.onFrame = { onFrame(c, $0) } }
    listener.start()
    wait(for: [ready], timeout: 5)
    return (listener, try XCTUnwrap(listener.port))
  }

  func connect(port: NWEndpoint.Port, identity: String, key: SymmetricKey) -> LinkConnection {
    LinkConnection(
      endpoint: .hostPort(host: "127.0.0.1", port: port),
      parameters: LinkTransport.clientParameters(identity: identity, key: key))
  }

  func testEchoWithMatchingKeyAmongSeveral() throws {
    let phoneKey = SymmetricKey(size: .bits256)
    let keys = [
      "dev.a": SymmetricKey(size: .bits256),
      "dev.phone": phoneKey,
      "pair.x": SymmetricKey(size: .bits256),
    ]
    let (listener, port) = try startListener(keys: keys) { c, frame in
      if case .chunk = frame.message {
        c.send(Frame(.chunk(ChunkHeader(batchID: UUID(), itemID: "Vestavěný", offset: 1)), body: frame.body))
      }
    }
    defer { listener.cancel() }

    let client = connect(port: port, identity: "dev.phone", key: phoneKey)
    let got = expectation(description: "reply")
    let payload = LinkCrypto.randomBytes(300_000)
    client.onReady = {
      // Only a cipher with an ephemeral key exchange.
      let tls = client.connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata
      XCTAssertEqual(
        tls.map { sec_protocol_metadata_get_negotiated_tls_ciphersuite($0.securityProtocolMetadata) },
        LinkTransport.cipherSuite)
      client.send(Frame(.chunk(ChunkHeader(batchID: UUID(), itemID: "x", offset: 0)), body: payload))
    }
    client.onFrame = { frame in
      if case .chunk(let h) = frame.message, h.itemID == "Vestavěný", frame.body == payload { got.fulfill() }
    }
    client.start()
    wait(for: [got], timeout: 10)
    client.cancel()
  }

  func testWrongKeyNeverGetsReady() throws {
    let (listener, port) = try startListener(keys: ["dev.phone": SymmetricKey(size: .bits256)]) { _, _ in }
    defer { listener.cancel() }

    let client = connect(port: port, identity: "dev.phone", key: SymmetricKey(size: .bits256))
    let closed = expectation(description: "closed")
    client.onReady = { XCTFail("ready with a wrong key") }
    client.onClose = { _ in closed.fulfill() }
    client.start()
    wait(for: [closed], timeout: 10)
  }

  func testUnknownIdentityNeverGetsReady() throws {
    let key = SymmetricKey(size: .bits256)
    let (listener, port) = try startListener(keys: ["dev.phone": key]) { _, _ in }
    defer { listener.cancel() }

    let client = connect(port: port, identity: "dev.stranger", key: key)
    let closed = expectation(description: "closed")
    client.onReady = { XCTFail("ready with an unknown identity") }
    client.onClose = { _ in closed.fulfill() }
    client.start()
    wait(for: [closed], timeout: 10)
  }

  func testReceiveBudgetPausesUntilProcessed() throws {
    let key = SymmetricKey(size: .bits256)
    let listener = try LinkListener(macID: UUID(), macName: "Test", keys: ["dev.phone": key], advertise: false)
    let ready = expectation(description: "listener ready")
    listener.onState = { if case .ready = $0 { ready.fulfill() } }
    let lock = NSLock()
    var received: [Int] = []
    var server: LinkConnection?
    let arrived = (0..<4).map { expectation(description: "frame \($0)") }
    listener.onConnection = { c in
      // A limit smaller than one frame: reading stops after each frame.
      c.receiveBudget = 100_000
      server = c
      c.onFrame = { frame in
        guard case .chunk(let h) = frame.message else { return }
        lock.lock(); received.append(Int(h.offset)); let n = received.count; lock.unlock()
        arrived[n - 1].fulfill()
      }
    }
    listener.start()
    wait(for: [ready], timeout: 5)
    defer { listener.cancel() }

    let client = LinkConnection(
      endpoint: .hostPort(host: "127.0.0.1", port: try XCTUnwrap(listener.port)),
      parameters: LinkTransport.clientParameters(identity: "dev.phone", key: key))
    client.onReady = {
      for i in 0..<4 {
        client.send(
          Frame(.chunk(ChunkHeader(batchID: UUID(), itemID: "x", offset: Int64(i))), body: Data(count: 200_000)))
      }
    }
    client.start()
    defer { client.cancel() }
    wait(for: [arrived[0]], timeout: 10)
    // Without a confirmation the next frame does not come.
    Thread.sleep(forTimeInterval: 0.5)
    lock.lock(); XCTAssertEqual(received, [0]); lock.unlock()
    // Each frame is confirmed when it arrives.
    for i in 1..<4 {
      server?.processed()
      wait(for: [arrived[i]], timeout: 10)
    }
    lock.lock(); XCTAssertEqual(received, [0, 1, 2, 3]); lock.unlock()
  }
}
