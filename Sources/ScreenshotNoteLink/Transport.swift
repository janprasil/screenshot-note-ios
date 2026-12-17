import CryptoKit
import Foundation
import Network
import Security

/// Encrypted iPhone ↔ Mac connection: TCP + TLS 1.2 ECDHE-PSK (forward secrecy), Bonjour even without shared Wi‑Fi.
/// Network.framework cannot do TLS 1.3 with PSK, hence 1.2 with an ephemeral key exchange.
public enum LinkTransport {
  public static let serviceType = "_snlink._tcp"

  /// Parameters for the iPhone: one identity and one key.
  public static func clientParameters(identity: String, key: SymmetricKey) -> NWParameters {
    parameters(tls: tls(keys: [(identity, key)]))
  }

  /// Parameters for the Mac: all paired keys and the active invite. The listener restarts after the keys change.
  public static func serverParameters(keys: [String: SymmetricKey]) -> NWParameters {
    let p = parameters(tls: tls(keys: keys.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))
    // A listener restart after the keys change stays on the same port.
    p.allowLocalEndpointReuse = true
    return p
  }

  /// Parameters for browsing Macs nearby.
  public static func browseParameters() -> NWParameters {
    let p = NWParameters()
    p.includePeerToPeer = true
    return p
  }

  public static let cipherSuite = tls_ciphersuite_t(rawValue: UInt16(TLS_ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256))!

  static func parameters(tls: NWProtocolTLS.Options) -> NWParameters {
    let tcp = NWProtocolTCP.Options()
    tcp.enableKeepalive = true
    tcp.keepaliveIdle = 10
    let p = NWParameters(tls: tls, tcp: tcp)
    p.includePeerToPeer = true
    return p
  }

  static func tls(keys: [(String, SymmetricKey)]) -> NWProtocolTLS.Options {
    let tls = NWProtocolTLS.Options()
    let sec = tls.securityProtocolOptions
    for (identity, key) in keys {
      let keyData = key.withUnsafeBytes { DispatchData(bytes: $0) }
      let idData = Data(identity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
      sec_protocol_options_add_pre_shared_key(sec, keyData as __DispatchData, idData as __DispatchData)
    }
    sec_protocol_options_append_tls_ciphersuite(sec, cipherSuite)
    sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv12)
    sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv12)
    return tls
  }
}

public enum LinkConnectionError: Error, Equatable {
  case closed
  case failed(String)
}

/// Framed connection. Callbacks run on its own serial queue.
public final class LinkConnection: @unchecked Sendable {
  public let connection: NWConnection
  public let queue = DispatchQueue(label: "screenshotnote.link.connection")
  private var decoder = FrameDecoder()
  private var finished = false
  /// Bytes of frames handed over for processing and not yet returned via `processed()`.
  private var pending = 0
  /// Wire sizes of handed-over frames, oldest first.
  private var sizes: [Int] = []
  private var paused = false

  /// How many bytes of frames in progress the connection tolerates before it stops reading. Nil: no limit.
  /// With a limit the receiver must call `processed()` after each frame. Set before `start()`.
  public var receiveBudget: Int?

  public var onReady: (() -> Void)?
  public var onFrame: ((Frame) -> Void)?
  /// Like `onFrame`, plus the frame's wire size for `processed(size:)`; takes precedence.
  public var onSizedFrame: ((Frame, Int) -> Void)?
  public var onClose: ((Error?) -> Void)?
  /// For the listener: the handshake ended (TLS done, or the connection closed).
  var onHandshakeEnded: (() -> Void)?

  public init(_ connection: NWConnection) {
    self.connection = connection
  }

  public convenience init(endpoint: NWEndpoint, parameters: NWParameters) {
    self.init(NWConnection(to: endpoint, using: parameters))
  }

  public func start() {
    connection.stateUpdateHandler = { [weak self] state in
      guard let self else { return }
      switch state {
      case .ready:
        self.endHandshake()
        self.onReady?()
        self.receive()
      case .failed(let error):
        self.finish(error)
      case .waiting(let error):
        // TLS with another key ends in the waiting state; we do not retry it.
        self.finish(error)
      case .cancelled:
        self.finish(nil)
      default:
        break
      }
    }
    connection.start(queue: queue)
  }

  public func send(_ frame: Frame, completion: ((Error?) -> Void)? = nil) {
    do {
      let data = try FrameCodec.encode(frame)
      connection.send(content: data, completion: .contentProcessed { completion?($0) })
    } catch {
      completion?(error)
    }
  }

  public func send(_ frame: Frame) async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      send(frame) { error in
        if let error { c.resume(throwing: error) } else { c.resume() }
      }
    }
  }

  public func cancel() {
    connection.cancel()
    // Cancelling before `start()` gives no state callback; the listener frees the slot anyway.
    queue.async { self.endHandshake() }
  }

  /// The receiver processed the oldest handed-over frame; reading resumes below the limit.
  /// Frames are returned in the order they arrived, each once.
  public func processed() { release(nil) }

  /// The receiver returned a frame of the given size from `onSizedFrame`, in any order.
  public func processed(size: Int) { release(size) }

  private func release(_ size: Int?) {
    queue.async { [self] in
      guard !sizes.isEmpty else { return }
      let i = size.flatMap { s in sizes.firstIndex(of: s) } ?? 0
      pending -= sizes.remove(at: i)
      if paused, !finished, pending < (receiveBudget ?? .max) {
        paused = false
        receive()
      }
    }
  }

  private func receive() {
    connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { [weak self] data, _, isComplete, error in
      guard let self else { return }
      if let data, !data.isEmpty {
        do {
          for (frame, size) in try self.decoder.feedSized(data) { self.deliver(frame, size: size) }
        } catch {
          self.connection.cancel()
          self.finish(error)
          return
        }
      }
      if let error { self.finish(error); return }
      if isComplete { self.connection.cancel(); return }
      // Above the limit no more data is read; TCP then slows the sender down.
      // Without unreturned frames it always reads, even with a zero limit.
      if let budget = self.receiveBudget, self.pending > 0, self.pending >= budget {
        self.paused = true
        return
      }
      self.receive()
    }
  }

  private func deliver(_ frame: Frame, size: Int) {
    if let onSizedFrame {
      if receiveBudget != nil {
        sizes.append(size)
        pending += size
      }
      onSizedFrame(frame, size)
      return
    }
    guard let onFrame else { return }
    // Only a frame the receiver got and can return is counted.
    if receiveBudget != nil {
      sizes.append(size)
      pending += size
    }
    onFrame(frame)
  }

  private func endHandshake() {
    let ended = onHandshakeEnded
    onHandshakeEnded = nil
    ended?()
  }

  private func finish(_ error: Error?) {
    guard !finished else { return }
    endHandshake()
    finished = true
    if error != nil { connection.cancel() }
    onClose?(error)
  }
}

/// Connection limits before TLS completes: idle connections from nearby must not take the slots of verified devices.
public struct HandshakeLimits: Sendable, Equatable {
  /// Maximum handshakes in progress in total; the rest of the connection limit stays for verified ones.
  public var maxPending: Int
  /// Maximum handshakes in progress from one address; a new connection pushes out the oldest from the same address.
  public var perHost: Int
  /// A handshake that has not finished by then is closed.
  public var timeout: TimeInterval

  public init(maxPending: Int = 6, perHost: Int = 2, timeout: TimeInterval = 5) {
    self.maxPending = maxPending
    self.perHost = perHost
    self.timeout = timeout
  }
}

/// Mac: accepts connections and announces itself over Bonjour.
public final class LinkListener: @unchecked Sendable {
  public let listener: NWListener
  private let queue = DispatchQueue(label: "screenshotnote.link.listener")
  public var limits = HandshakeLimits()
  /// Handshakes in progress, oldest first.
  private var pending: [(id: ObjectIdentifier, host: String, link: LinkConnection)] = []

  public var onConnection: ((LinkConnection) -> Void)?
  public var onState: ((NWListener.State) -> Void)?

  public init(
    macID: UUID, macName: String, keys: [String: SymmetricKey], port: NWEndpoint.Port = .any, advertise: Bool = true
  ) throws {
    listener = try NWListener(using: LinkTransport.serverParameters(keys: keys), on: port)
    if advertise {
      let txt = NWTXTRecord(["mac": macID.uuidString, "v": String(linkProtocolVersion)])
      listener.service = NWListener.Service(name: macName, type: LinkTransport.serviceType, txtRecord: txt)
    }
  }

  public var port: NWEndpoint.Port? { listener.port }

  public func start() {
    listener.stateUpdateHandler = { [weak self] in self?.onState?($0) }
    listener.newConnectionHandler = { [weak self] c in
      guard let self else { c.cancel(); return }
      let link = LinkConnection(c)
      self.admit(link, host: Self.host(of: c.endpoint))
      self.onConnection?(link)
      link.start()
    }
    listener.start(queue: queue)
  }

  public func cancel() { listener.cancel() }

  /// Number of handshakes in progress (for tests).
  public var pendingHandshakes: Int { queue.sync { pending.count } }

  static func host(of endpoint: NWEndpoint) -> String {
    if case .hostPort(let host, _) = endpoint { return "\(host)" }
    return "\(endpoint)"
  }

  /// Runs on the listener queue: queues the handshake, pushes out the oldest above the limit and enforces the timeout.
  private func admit(_ link: LinkConnection, host: String) {
    let id = ObjectIdentifier(link)
    let sameHost = pending.filter { $0.host == host }
    if sameHost.count >= max(limits.perHost, 1) { evict(sameHost[0].id) }
    if pending.count >= max(limits.maxPending, 1) { evict(pending[0].id) }
    pending.append((id, host, link))
    link.onHandshakeEnded = { [weak self] in self?.queue.async { self?.pending.removeAll { $0.id == id } } }
    queue.asyncAfter(deadline: .now() + limits.timeout) { [weak self, weak link] in
      guard let self, self.pending.contains(where: { $0.id == id }) else { return }
      // A verified connection whose removal from the queue has not run yet is not cancelled.
      if let link, case .ready = link.connection.state { self.pending.removeAll { $0.id == id }; return }
      self.evict(id)
    }
  }

  private func evict(_ id: ObjectIdentifier) {
    guard let i = pending.firstIndex(where: { $0.id == id }) else { return }
    let link = pending.remove(at: i).link
    link.cancel()
  }
}

public struct DiscoveredMac: Equatable, Sendable, Identifiable {
  public var id: String { name }
  public var name: String
  public var macID: UUID?
  public var endpoint: NWEndpoint
  /// Protocol version from Bonjour TXT; nil for a Mac that does not announce it.
  public var version: Int?

  public init(name: String, macID: UUID?, endpoint: NWEndpoint, version: Int? = nil) {
    self.name = name
    self.macID = macID
    self.endpoint = endpoint
    self.version = version
  }

  /// Which app to update before connecting to this Mac.
  public var outdated: LinkOutdated? { version.flatMap { LinkOutdated.between(phone: linkProtocolVersion, mac: $0) } }
}

/// iPhone: browses Macs nearby.
public final class LinkBrowser: @unchecked Sendable {
  private let browser = NWBrowser(
    for: .bonjourWithTXTRecord(type: LinkTransport.serviceType, domain: nil), using: LinkTransport.browseParameters())
  private let queue = DispatchQueue(label: "screenshotnote.link.browser")

  public var onChange: (([DiscoveredMac]) -> Void)?
  public var onState: ((NWBrowser.State) -> Void)?

  public init() {}

  public func start() {
    browser.stateUpdateHandler = { [weak self] in self?.onState?($0) }
    browser.browseResultsChangedHandler = { [weak self] results, _ in
      let macs: [DiscoveredMac] = results.compactMap { r in
        guard case .service(let name, _, _, _) = r.endpoint else { return nil }
        var macID: UUID?
        var version: Int?
        if case .bonjour(let txt) = r.metadata {
          macID = txt["mac"].flatMap(UUID.init(uuidString:))
          version = txt["v"].flatMap(Int.init)
        }
        return DiscoveredMac(name: name, macID: macID, endpoint: r.endpoint, version: version)
      }
      self?.onChange?(macs.sorted { $0.name < $1.name })
    }
    browser.start(queue: queue)
  }

  public func cancel() { browser.cancel() }
}
