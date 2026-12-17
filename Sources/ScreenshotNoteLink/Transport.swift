import CryptoKit
import Foundation
import Network
import Security

/// Šifrované spojení iPhone ↔ Mac: TCP + TLS 1.2 ECDHE-PSK (forward secrecy), Bonjour i bez společné Wi‑Fi.
/// TLS 1.3 s PSK Network.framework neumí, proto 1.2 s efemérní výměnou klíčů.
public enum LinkTransport {
  public static let serviceType = "_snlink._tcp"

  /// Parametry pro iPhone: jedna identita a jeden klíč.
  public static func clientParameters(identity: String, key: SymmetricKey) -> NWParameters {
    parameters(tls: tls(keys: [(identity, key)]))
  }

  /// Parametry pro Mac: všechny spárované klíče a aktivní pozvánka. Po změně klíčů se listener restartuje.
  public static func serverParameters(keys: [String: SymmetricKey]) -> NWParameters {
    let p = parameters(tls: tls(keys: keys.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }))
    // Restart listeneru po změně klíčů zůstane na stejném portu.
    p.allowLocalEndpointReuse = true
    return p
  }

  /// Parametry pro hledání Maců v okolí.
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

/// Rámcované spojení. Zpětná volání běží na vlastní sériové frontě.
public final class LinkConnection: @unchecked Sendable {
  public let connection: NWConnection
  public let queue = DispatchQueue(label: "screenshotnote.link.connection")
  private var decoder = FrameDecoder()
  private var finished = false
  /// Bajty rámců předaných ke zpracování a dosud nevrácených přes `processed()`.
  private var pending = 0
  /// Velikosti předaných rámců na drátě, nejstarší první.
  private var sizes: [Int] = []
  private var paused = false

  /// Kolik bajtů rozpracovaných rámců spojení snese, než přestane číst. Nil: bez limitu.
  /// S limitem musí příjemce po každém rámci zavolat `processed()`. Nastavit před `start()`.
  public var receiveBudget: Int?

  public var onReady: (() -> Void)?
  public var onFrame: ((Frame) -> Void)?
  /// Jako `onFrame`, navíc s velikostí rámce na drátě pro `processed(size:)`; má přednost.
  public var onSizedFrame: ((Frame, Int) -> Void)?
  public var onClose: ((Error?) -> Void)?
  /// Pro listener: handshake skončil (TLS hotové, nebo spojení zavřené).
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
        // TLS s jiným klíčem končí ve stavu waiting; neopakujeme ho.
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
    // Zrušení před `start()` nedá stavový callback; listener místo uvolní i tak.
    queue.async { self.endHandshake() }
  }

  /// Příjemce zpracoval nejstarší předaný rámec; po poklesu pod limit se znovu čte.
  /// Rámce se vrací v pořadí, v jakém přišly, každý jednou.
  public func processed() { release(nil) }

  /// Příjemce vrátil rámec dané velikosti z `onSizedFrame`, v libovolném pořadí.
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
      // Nad limitem se další data nečtou; TCP pak přibrzdí odesílatele.
      // Bez nevrácených rámců se čte vždy, i s nulovým limitem.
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
    // Počítá se jen rámec, který příjemce dostal a může vrátit.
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

/// Meze spojení před dokončeným TLS: nečinná spojení z okolí nesmí obsadit místa ověřených zařízení.
public struct HandshakeLimits: Sendable, Equatable {
  /// Nejvýš rozpracovaných handshaků celkem; zbytek limitu spojení zůstává ověřeným.
  public var maxPending: Int
  /// Nejvýš rozpracovaných handshaků z jedné adresy; nové spojení vytlačí nejstarší z téže adresy.
  public var perHost: Int
  /// Handshake, který do té doby neskončí, se zavře.
  public var timeout: TimeInterval

  public init(maxPending: Int = 6, perHost: Int = 2, timeout: TimeInterval = 5) {
    self.maxPending = maxPending
    self.perHost = perHost
    self.timeout = timeout
  }
}

/// Mac: přijímá spojení a ohlašuje se přes Bonjour.
public final class LinkListener: @unchecked Sendable {
  public let listener: NWListener
  private let queue = DispatchQueue(label: "screenshotnote.link.listener")
  public var limits = HandshakeLimits()
  /// Rozpracované handshaky, nejstarší první.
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

  /// Počet rozpracovaných handshaků (pro testy).
  public var pendingHandshakes: Int { queue.sync { pending.count } }

  static func host(of endpoint: NWEndpoint) -> String {
    if case .hostPort(let host, _) = endpoint { return "\(host)" }
    return "\(endpoint)"
  }

  /// Běží na frontě listeneru: zařadí handshake, vytlačí nejstarší nad limitem a hlídá časový limit.
  private func admit(_ link: LinkConnection, host: String) {
    let id = ObjectIdentifier(link)
    let sameHost = pending.filter { $0.host == host }
    if sameHost.count >= max(limits.perHost, 1) { evict(sameHost[0].id) }
    if pending.count >= max(limits.maxPending, 1) { evict(pending[0].id) }
    pending.append((id, host, link))
    link.onHandshakeEnded = { [weak self] in self?.queue.async { self?.pending.removeAll { $0.id == id } } }
    queue.asyncAfter(deadline: .now() + limits.timeout) { [weak self, weak link] in
      guard let self, self.pending.contains(where: { $0.id == id }) else { return }
      // Ověřené spojení, jehož odhlášení z fronty ještě nedoběhlo, se neruší.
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
  /// Verze protokolu z Bonjour TXT; nil u Macu, který ji neohlašuje.
  public var version: Int?

  public init(name: String, macID: UUID?, endpoint: NWEndpoint, version: Int? = nil) {
    self.name = name
    self.macID = macID
    self.endpoint = endpoint
    self.version = version
  }

  /// Kterou appku aktualizovat, než se k tomuto Macu půjde připojit.
  public var outdated: LinkOutdated? { version.flatMap { LinkOutdated.between(phone: linkProtocolVersion, mac: $0) } }
}

/// iPhone: hledá Macy v okolí.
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
