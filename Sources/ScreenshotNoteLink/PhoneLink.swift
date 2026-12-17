import CryptoKit
import Foundation
import Network

/// A paired Mac as the iPhone remembers it. The key belongs in the Keychain.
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
  /// The protocol versions do not match; says which app to update.
  case outdated(LinkOutdated)
  case unexpected(String)
  case closed
  case timeout
  /// No Mac found with this `macID` passed TLS: the Mac does not know this iPhone, or another service pretends to be
  /// it.
  case unverified
}

/// Delivered frames and their waiters. A lock instead of an actor to keep the frame order.
final class Inbox: @unchecked Sendable {
  /// How many unclaimed frames and bytes are kept; older ones are dropped.
  static let maxPending = 64
  static let maxPendingBytes = 8 << 20
  /// A connection holds at most the inbox plus one frame; above that the inbox always drops something, so reading
  /// never stalls.
  static let receiveBudget = maxPendingBytes + FrameCodec.maxHeader + FrameCodec.maxBody + 64
  /// An answer nobody waited for is dropped after a minute.
  static let maxAge: TimeInterval = 60

  private struct Waiter {
    var id: UUID
    var match: (Frame) -> Bool
    var c: CheckedContinuation<Frame, Error>
  }

  /// Called for every frame the inbox handed over or dropped; the connection then reads on.
  var released: (@Sendable (Int) -> Void)?
  private let lock = NSLock()
  private var frames: [Frame] = []
  /// Size on the wire and arrival time, parallel to `frames`.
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

/// One open connection from the iPhone to the Mac.
public final class PhoneSession: @unchecked Sendable {
  static let openTimeout: TimeInterval = 15

  let link: LinkConnection
  let inbox = Inbox()
  private let lock = NSLock()
  private var openContinuation: CheckedContinuation<Void, Error>?
  /// An open result that arrived before anyone waited for it.
  private var openOutcome: Result<Void, Error>?
  private var closeHandlers: [(Error?) -> Void] = []
  private var closed = false

  public internal(set) var macID: UUID?
  public internal(set) var macName = ""

  init(link: LinkConnection) {
    self.link = link
    // The Mac does not send batch data to the iPhone; such a frame ends the connection.
    // Unclaimed frames keep the connection under the limit; above it, it stops reading.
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

  /// Called once when the connection ends.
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

  /// Waits for an answer; an error message from the Mac is thrown.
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

  /// Sends a batch; continues where the Mac stopped. `read` returns a chunk of a file from the given offset.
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
    // The Mac can reject the batch right away, or return the result of an already delivered batch.
    guard case .resume(let resume) = reply else {
      if case .result(let r) = reply { return r }
      throw PhoneLinkError.unexpected("no resume")
    }
    // The offset from the Mac is clamped to the valid range.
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

/// iPhone side: pairing and connecting to a paired Mac.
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

  /// Pairs with a Mac. `confirm` shows the verification code (the same as on the Mac) and returns whether the user
  /// confirmed it on the iPhone.
  /// Returns the Mac once both sides confirmed and the Mac saved the key; otherwise `rejected(.pairingDeclined)`.
  /// `confirm` must react to task cancellation (a failure on the Mac side cancels it).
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
    // Confirmation on the Mac and on the iPhone run concurrently; an error or decline on one side cancels the other.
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
            // The Mac only waits for the iPhone now; a closed connection or an error from the Mac ends the code prompt.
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
    // The key is valid once the Mac saves it; without confirmation each side would have a different one.
    let paired = PairedMac(macID: accepted.macID, macName: accepted.macName, deviceKey: deviceKey)
    do {
      _ = try await session.expect {
        if case .pairFinished = $0 { return true }; return nil
      }
    } catch {
      // A rejection from the Mac or a cancellation stands; a lost confirmation is verified by signing in with the new
      // key.
      if [.terminal, .cancelled].contains(error.linkDisposition) { throw error }
      session.close()
      do { try await connect(to: paired, endpoint: endpoint).close() } catch {
        // A verified rejection with the new key stands with the exact reason; anything else means unconfirmed pairing.
        if [.terminal, .cancelled].contains(error.linkDisposition) { throw error }
        throw PhoneLinkError.closed
      }
    }
    return paired
  }

  /// Tries all services found with the same `macID`; a fake service thus cannot block the real Mac.
  /// A rejection from a Mac that passed TLS with this iPhone's key applies right away (`linkDisposition`); only TLS
  /// failures
  /// give `unverified`, otherwise the last error of a service that did not reject TLS.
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
