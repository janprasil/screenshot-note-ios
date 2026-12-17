import CryptoKit
import Foundation
import Network

/// Spárovaný Mac, jak si ho pamatuje iPhone. Klíč patří do Keychainu.
public struct PairedMac: Codable, Equatable, Sendable, Identifiable {
  public var id: UUID { macID }
  public var macID: UUID
  public var macName: String
  public var deviceKey: Data

  public init(macID: UUID, macName: String, deviceKey: Data) {
    self.macID = macID
    self.macName = macName
    self.deviceKey = deviceKey
  }
}

public enum PhoneLinkError: Error, Equatable {
  case rejected(LinkErrorCode)
  /// Verze protokolu se neshodují; říká, kterou appku aktualizovat.
  case outdated(LinkOutdated)
  case unexpected(String)
  case closed
  case timeout
  /// Žádný nalezený Mac s tímto `macID` neprošel TLS: Mac iPhone nezná, nebo se vydává za něj cizí služba.
  case unverified
}

/// Doručené rámce a čekatelé na ně. Zámek místo actoru, aby se zachovalo pořadí rámců.
final class Inbox: @unchecked Sendable {
  /// Kolik nevyzvednutých rámců a bajtů se drží; starší se zahodí.
  static let maxPending = 64
  static let maxPendingBytes = 8 << 20
  /// Spojení drží nejvýš inbox plus jeden rámec; nad tím inbox vždy něco zahodí, takže čtení nestojí.
  static let receiveBudget = maxPendingBytes + FrameCodec.maxHeader + FrameCodec.maxBody + 64
  /// Odpověď, na kterou nikdo nečekal, se po minutě zahodí.
  static let maxAge: TimeInterval = 60

  private struct Waiter {
    var id: UUID
    var match: (Frame) -> Bool
    var c: CheckedContinuation<Frame, Error>
  }

  /// Volá se pro každý rámec, který inbox předal nebo zahodil; spojení pak čte dál.
  var released: (@Sendable (Int) -> Void)?
  private let lock = NSLock()
  private var frames: [Frame] = []
  /// Velikost na drátě a čas příchodu, souběžně s `frames`.
  private var meta: [(size: Int, at: Date)] = []
  private var waiters: [Waiter] = []
  private var closedError: Error?

  func push(_ frame: Frame, size: Int = 0, now: Date = Date()) {
    lock.lock()
    if let i = waiters.firstIndex(where: { $0.match(frame) }) {
      let w = waiters.remove(at: i)
      lock.unlock()
      w.c.resume(returning: frame)
      released?(size)
      return
    }
    frames.append(frame)
    meta.append((size, now))
    var dropped: [Int] = []
    func dropFirst() { frames.removeFirst(); dropped.append(meta.removeFirst().size) }
    while let first = meta.first, frames.count > 1, now.timeIntervalSince(first.at) > Self.maxAge { dropFirst() }
    while frames.count > Self.maxPending { dropFirst() }
    while frames.count > 1, meta.reduce(0, { $0 + $1.size }) > Self.maxPendingBytes { dropFirst() }
    lock.unlock()
    for size in dropped { released?(size) }
  }

  func close(_ error: Error) {
    lock.lock()
    closedError = closedError ?? error
    let pending = waiters
    waiters.removeAll()
    lock.unlock()
    for w in pending { w.c.resume(throwing: error) }
  }

  func next(timeout: TimeInterval, where match: @escaping (Frame) -> Bool) async throws -> Frame {
    let id = UUID()
    let timer = Task { [weak self] in
      try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
      self?.fail(id, PhoneLinkError.timeout)
    }
    defer { timer.cancel() }
    return try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (c: CheckedContinuation<Frame, Error>) in
        lock.lock()
        if let i = frames.firstIndex(where: match) {
          let f = frames.remove(at: i)
          let size = meta.remove(at: i).size
          lock.unlock()
          c.resume(returning: f)
          released?(size)
        } else if let closedError {
          lock.unlock()
          c.resume(throwing: closedError)
        } else if Task.isCancelled {
          lock.unlock()
          c.resume(throwing: CancellationError())
        } else {
          waiters.append(Waiter(id: id, match: match, c: c))
          lock.unlock()
        }
      }
    } onCancel: {
      fail(id, CancellationError())
    }
  }

  private func fail(_ id: UUID, _ error: Error) {
    lock.lock()
    guard let i = waiters.firstIndex(where: { $0.id == id }) else { lock.unlock(); return }
    let w = waiters.remove(at: i)
    lock.unlock()
    w.c.resume(throwing: error)
  }
}

/// Jedno otevřené spojení z iPhonu na Mac.
public final class PhoneSession: @unchecked Sendable {
  static let openTimeout: TimeInterval = 15

  let link: LinkConnection
  let inbox = Inbox()
  private let lock = NSLock()
  private var openContinuation: CheckedContinuation<Void, Error>?
  /// Výsledek otevření, který přišel dřív, než na něj někdo čekal.
  private var openOutcome: Result<Void, Error>?
  private var closeHandlers: [(Error?) -> Void] = []
  private var closed = false

  public internal(set) var macID: UUID?
  public internal(set) var macName = ""

  init(link: LinkConnection) {
    self.link = link
    // Mac iPhonu data dávky neposílá; takový rámec spojení ukončí.
    // Nevyzvednuté rámce drží spojení pod limitem; nad ním přestane číst.
    link.receiveBudget = Inbox.receiveBudget
    inbox.released = { [weak link] size in link?.processed(size: size) }
    link.onSizedFrame = { [inbox, weak link] f, size in
      if case .chunk = f.message { link?.cancel(); return }
      inbox.push(f, size: size)
    }
    link.onReady = { [weak self] in self?.resolveOpen(nil) }
    link.onClose = { [weak self] e in
      guard let self else { return }
      self.inbox.close(e ?? PhoneLinkError.closed)
      self.resolveOpen(e ?? PhoneLinkError.closed)
      self.lock.lock()
      self.closed = true
      let handlers = self.closeHandlers
      self.lock.unlock()
      handlers.forEach { $0(e) }
    }
  }

  /// Zavolá se jednou, když spojení skončí.
  public func onClosed(_ handler: @escaping (Error?) -> Void) {
    lock.lock()
    if closed { lock.unlock(); handler(nil); return }
    closeHandlers.append(handler)
    lock.unlock()
  }

  private func resolveOpen(_ error: Error?) {
    lock.lock()
    guard openOutcome == nil else { lock.unlock(); return }
    let outcome: Result<Void, Error> = error.map { .failure($0) } ?? .success(())
    openOutcome = outcome
    let c = openContinuation
    openContinuation = nil
    lock.unlock()
    c?.resume(with: outcome)
  }

  func open() async throws {
    let timer = Task { [weak self] in
      try await Task.sleep(nanoseconds: UInt64(Self.openTimeout * 1_000_000_000))
      self?.resolveOpen(PhoneLinkError.timeout)
      self?.close()
    }
    defer { timer.cancel() }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
        lock.lock()
        if let outcome = openOutcome {
          lock.unlock()
          c.resume(with: outcome)
          return
        }
        openContinuation = c
        lock.unlock()
        link.start()
      }
    } onCancel: {
      resolveOpen(CancellationError())
      close()
    }
  }

  func send(_ frame: Frame) async throws { try await link.send(frame) }

  /// Čeká na odpověď; chybová zpráva od Macu se vyhodí.
  func expect<T>(timeout: TimeInterval = LinkTiming.requestTimeout, _ pick: @escaping (LinkMessage) -> T?) async throws
    -> (T, Frame)
  {
    let frame = try await inbox.next(timeout: timeout) { f in
      if case .error = f.message { return true }
      return pick(f.message) != nil
    }
    if case .error(let code, let macVersion) = frame.message {
      if code == .versionMismatch {
        throw PhoneLinkError.outdated(LinkOutdated.between(phone: linkProtocolVersion, mac: macVersion) ?? .unknown)
      }
      throw PhoneLinkError.rejected(code)
    }
    return (pick(frame.message)!, frame)
  }

  public func displays() async throws -> [DisplayInfo] {
    try await send(Frame(.listDisplays))
    return try await expect {
      if case .displays(let d) = $0 { return d }; return nil
    }.0
  }

  public func library() async throws -> LibrarySnapshot {
    try await send(Frame(.listLibrary))
    return try await expect {
      if case .library(let l) = $0 { return l }; return nil
    }.0
  }

  public func capture(_ request: CaptureRequest) async throws -> CaptureResult {
    try await send(Frame(.capture(request)))
    return try await expect(timeout: LinkTiming.captureTimeout) {
      if case .captureResult(let r) = $0, r.requestID == request.requestID { return r }; return nil
    }.0
  }

  public func finishSeries(_ seriesID: UUID) async throws {
    try await send(Frame(.finishSeries(seriesID: seriesID)))
  }

  /// Pošle dávku; naváže tam, kde Mac skončil. `read` vrací kousek souboru od daného offsetu.
  public func send(
    batch: BatchHeader, read: @escaping (ItemHeader, Int64, Int) async throws -> Data,
    progress: ((Int64, Int64) -> Void)? = nil
  ) async throws -> BatchResult {
    try await send(Frame(.batchBegin(batch)))
    enum BeginReply { case resume(ResumeState), result(BatchResult) }
    let reply = try await expect { m -> BeginReply? in
      if case .resume(let r) = m, r.batchID == batch.batchID { return .resume(r) }
      if case .batchResult(let r) = m, r.batchID == batch.batchID { return .result(r) }
      return nil
    }.0
    // Mac může dávku odmítnout hned, nebo vrátit výsledek už doručené dávky.
    guard case .resume(let resume) = reply else {
      if case .result(let r) = reply { return r }
      throw PhoneLinkError.unexpected("no resume")
    }
    // Offset od Macu se ořízne do platného rozsahu.
    func resumeOffset(_ item: ItemHeader) -> Int64 { max(0, min(resume.received[item.id] ?? 0, item.byteCount)) }
    let total = batch.items.reduce(Int64(0)) { $0 + $1.byteCount }
    var sent = batch.items.reduce(Int64(0)) { $0 + resumeOffset($1) }
    for item in batch.items {
      var offset = resumeOffset(item)
      while offset < item.byteCount {
        try Task.checkCancellation()
        let data = try await read(item, offset, Int(min(Int64(FrameCodec.chunkSize), item.byteCount - offset)))
        guard !data.isEmpty else { throw PhoneLinkError.unexpected("short read") }
        try await send(Frame(.chunk(ChunkHeader(batchID: batch.batchID, itemID: item.id, offset: offset)), body: data))
        offset += Int64(data.count)
        sent += Int64(data.count)
        progress?(sent, total)
      }
    }
    try await send(Frame(.batchEnd(batchID: batch.batchID)))
    return try await expect(timeout: LinkTiming.batchEndTimeout) {
      if case .batchResult(let r) = $0, r.batchID == batch.batchID { return r }; return nil
    }.0
  }

  public func close() { link.cancel() }
}

/// iPhone strana: párování a připojení ke spárovanému Macu.
private enum PairStep: Sendable {
  case phone(Bool)
  case mac(PairAccepted)
}

public struct PhoneLink: Sendable {
  public var deviceID: UUID
  public var deviceName: String

  public init(deviceID: UUID, deviceName: String) {
    self.deviceID = deviceID
    self.deviceName = deviceName
  }

  /// Spáruje se s Macem. `confirm` ukáže ověřovací kód (stejný jako na Macu) a vrátí, jestli ho uživatel na iPhonu potvrdil.
  /// Mac se vrátí, až potvrdí obě strany a Mac klíč uloží; jinak `rejected(.pairingDeclined)`.
  /// `confirm` musí reagovat na zrušení úlohy (selhání na straně Macu ji zruší).
  public func pair(invite: PairingInvite, endpoint: NWEndpoint, confirm: @escaping @Sendable (String) async -> Bool)
    async throws -> PairedMac
  {
    guard !invite.isExpired() else { throw PhoneLinkError.rejected(.inviteExpired) }
    let session = PhoneSession(
      link: LinkConnection(
        endpoint: endpoint, parameters: LinkTransport.clientParameters(identity: invite.pskIdentity, key: invite.psk)))
    defer { session.close() }
    try await session.open()
    let nonce = LinkCrypto.randomBytes(16)
    let ephemeral = Curve25519.KeyAgreement.PrivateKey()
    let phoneKey = ephemeral.publicKey.rawRepresentation
    try await session.send(
      Frame(
        .pairRequest(
          PairRequest(
            inviteID: invite.inviteID, phoneID: deviceID, phoneName: deviceName, phoneNonce: nonce, phoneKey: phoneKey))
      ))
    let (macNonce, macKey) = try await session.expect { m -> (Data, Data)? in
      if case .pairChallenge(let n, let k) = m { return (n, k) }
      return nil
    }.0
    let deviceKey = try LinkCrypto.deviceKey(
      privateKey: ephemeral, peerKey: macKey, secret: invite.secret, phoneKey: phoneKey, macKey: macKey)
    let code = LinkCrypto.verificationCode(
      secret: invite.secret, phoneNonce: nonce, macNonce: macNonce, phoneKey: phoneKey, macKey: macKey)
    // Potvrzení na Macu a na iPhonu běží souběžně; chyba nebo odmítnutí jedné strany zruší druhou.
    let accepted = try await withThrowingTaskGroup(of: PairStep.self) { group -> PairAccepted in
      group.addTask { .phone(await confirm(code)) }
      group.addTask {
        .mac(
          try await session.expect(timeout: PairingInvite.lifetime) {
            if case .pairAccepted(let a) = $0 { return a }; return nil
          }.0)
      }
      var phoneConfirmed = false, macAccepted: PairAccepted?
      do {
        while let step = try await group.next() {
          switch step {
          case .phone(let ok):
            guard ok else { throw PhoneLinkError.rejected(.pairingDeclined) }
            phoneConfirmed = true
          case .mac(let answer):
            macAccepted = answer
            // Mac už čeká jen na iPhone; zavřené spojení nebo chyba od Macu ukončí výzvu s kódem.
            if !phoneConfirmed {
              group.addTask {
                _ = try await session.expect(timeout: LinkTiming.pairConfirmGuard) { _ -> Bool? in nil }
                throw PhoneLinkError.closed
              }
            }
          }
          if phoneConfirmed, let macAccepted {
            group.cancelAll()
            return macAccepted
          }
        }
      } catch {
        group.cancelAll()
        session.close()
        throw error
      }
      throw PhoneLinkError.closed
    }
    guard accepted.macID == invite.macID else { throw PhoneLinkError.unexpected("mac mismatch") }
    try await session.send(Frame(.pairConfirmed))
    // Klíč platí, až ho Mac uloží; bez potvrzení by každá strana měla jiný.
    let paired = PairedMac(macID: accepted.macID, macName: accepted.macName, deviceKey: deviceKey)
    do {
      _ = try await session.expect {
        if case .pairFinished = $0 { return true }; return nil
      }
    } catch {
      // Odmítnutí od Macu nebo zrušení platí; ztracené potvrzení ověří přihlášení novým klíčem.
      if [.terminal, .cancelled].contains(error.linkDisposition) { throw error }
      session.close()
      do { try await connect(to: paired, endpoint: endpoint).close() } catch {
        // Ověřené odmítnutí novým klíčem platí s přesným důvodem; ostatní znamená nepotvrzené párování.
        if [.terminal, .cancelled].contains(error.linkDisposition) { throw error }
        throw PhoneLinkError.closed
      }
    }
    return paired
  }

  /// Zkusí všechny nalezené služby se stejným `macID`; podvržená služba tak nezablokuje skutečný Mac.
  /// Odmítnutí od Macu, který prošel TLS s klíčem tohoto iPhonu, platí hned (`linkDisposition`); samá selhání TLS
  /// dají `unverified`, jinak poslední chyba služby, která TLS neodmítla.
  public func connect(to mac: PairedMac, candidates: [NWEndpoint]) async throws -> PhoneSession {
    var last: Error?
    var sawTLS = false
    for endpoint in candidates {
      do { return try await connect(to: mac, endpoint: endpoint) } catch {
        switch error.linkDisposition {
        case .terminal, .cancelled: throw error
        case .unverifiedTLS: sawTLS = true
        case .tryNextCandidate: last = error
        }
      }
    }
    if let last { throw last }
    throw sawTLS ? PhoneLinkError.unverified : PhoneLinkError.timeout
  }

  public func connect(to mac: PairedMac, endpoint: NWEndpoint) async throws -> PhoneSession {
    let session = PhoneSession(
      link: LinkConnection(
        endpoint: endpoint,
        parameters: LinkTransport.clientParameters(
          identity: LinkCrypto.deviceIdentity(deviceID), key: LinkCrypto.devicePSK(mac.deviceKey))))
    do {
      try await session.open()
      try await session.send(Frame(.hello(Hello(deviceID: deviceID, deviceName: deviceName))))
      let nonce = try await session.expect {
        if case .challenge(let n) = $0 { return n }; return nil
      }.0
      let proof = LinkCrypto.proof(deviceKey: mac.deviceKey, nonce: nonce, deviceID: deviceID)
      try await session.send(Frame(.hello(Hello(deviceID: deviceID, deviceName: deviceName, proof: proof))))
      let (ready, _) = try await session.expect { m -> (UUID, String)? in
        if case .ready(let id, let name) = m { return (id, name) }
        return nil
      }
      guard ready.0 == mac.macID else { throw PhoneLinkError.unexpected("mac mismatch") }
      session.macID = ready.0
      session.macName = ready.1
      return session
    } catch {
      session.close()
      throw error
    }
  }
}
