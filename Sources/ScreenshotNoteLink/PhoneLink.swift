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
  case unexpected(String)
  case closed
  case timeout
}

/// Doručené rámce a čekatelé na ně.
actor Inbox {
  private var frames: [Frame] = []
  private var waiters: [(id: UUID, match: (Frame) -> Bool, c: CheckedContinuation<Frame, Error>)] = []
  private var closedError: Error?

  func push(_ frame: Frame) {
    if let i = waiters.firstIndex(where: { $0.match(frame) }) {
      waiters.remove(at: i).c.resume(returning: frame)
    } else {
      frames.append(frame)
    }
  }

  func close(_ error: Error) {
    closedError = error
    for w in waiters { w.c.resume(throwing: error) }
    waiters.removeAll()
  }

  func next(timeout: TimeInterval, where match: @escaping (Frame) -> Bool) async throws -> Frame {
    if let i = frames.firstIndex(where: match) { return frames.remove(at: i) }
    if let closedError { throw closedError }
    let id = UUID()
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
      await self?.expire(id)
    }
    return try await withCheckedThrowingContinuation { c in waiters.append((id, match, c)) }
  }

  private func expire(_ id: UUID) {
    guard let i = waiters.firstIndex(where: { $0.id == id }) else { return }
    waiters.remove(at: i).c.resume(throwing: PhoneLinkError.timeout)
  }
}

/// Jedno otevřené spojení z iPhonu na Mac.
public final class PhoneSession: @unchecked Sendable {
  let link: LinkConnection
  let inbox = Inbox()
  public internal(set) var macName = ""

  init(link: LinkConnection) {
    self.link = link
    link.onFrame = { [inbox] f in Task { await inbox.push(f) } }
    link.onClose = { [inbox] e in Task { await inbox.close(e ?? PhoneLinkError.closed) } }
  }

  func open() async throws {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
      var done = false
      link.onReady = { if !done { done = true; c.resume() } }
      let previous = link.onClose
      link.onClose = { e in
        previous?(e)
        if !done { done = true; c.resume(throwing: e ?? PhoneLinkError.closed) }
      }
      link.start()
    }
  }

  func send(_ frame: Frame) async throws { try await link.send(frame) }

  /// Čeká na odpověď; chybová zpráva od Macu se vyhodí.
  func expect<T>(timeout: TimeInterval = 15, _ pick: @escaping (LinkMessage) -> T?) async throws -> (T, Frame) {
    let frame = try await inbox.next(timeout: timeout) { f in
      if case .error = f.message { return true }
      return pick(f.message) != nil
    }
    if case .error(let code) = frame.message { throw PhoneLinkError.rejected(code) }
    return (pick(frame.message)!, frame)
  }

  public func displays() async throws -> [DisplayInfo] {
    try await send(Frame(.listDisplays))
    return try await expect { if case .displays(let d) = $0 { return d }; return nil }.0
  }

  public func library() async throws -> LibrarySnapshot {
    try await send(Frame(.listLibrary))
    return try await expect { if case .library(let l) = $0 { return l }; return nil }.0
  }

  public func capture(_ request: CaptureRequest) async throws -> CaptureResult {
    try await send(Frame(.capture(request)))
    return try await expect(timeout: 20) { if case .captureResult(let r) = $0, r.requestID == request.requestID { return r }; return nil }.0
  }

  public func finishSeries(_ seriesID: UUID) async throws {
    try await send(Frame(.finishSeries(seriesID: seriesID)))
  }

  /// Pošle dávku; naváže tam, kde Mac skončil. `read` vrací kousek souboru od daného offsetu.
  public func send(batch: BatchHeader, read: @escaping (ItemHeader, Int64, Int) async throws -> Data, progress: ((Int64, Int64) -> Void)? = nil) async throws -> BatchResult {
    try await send(Frame(.batchBegin(batch)))
    enum BeginReply { case resume(ResumeState), result(BatchResult) }
    let reply = try await expect { m -> BeginReply? in
      if case .resume(let r) = m, r.batchID == batch.batchID { return .resume(r) }
      if case .batchResult(let r) = m, r.batchID == batch.batchID { return .result(r) }
      return nil
    }.0
    // Mac může dávku odmítnout hned, třeba když relaci nezná.
    guard case .resume(let resume) = reply else {
      if case .result(let r) = reply { return r }
      throw PhoneLinkError.unexpected("no resume")
    }
    let total = batch.items.reduce(Int64(0)) { $0 + $1.byteCount }
    var sent = batch.items.reduce(Int64(0)) { $0 + min(resume.received[$1.id] ?? 0, $1.byteCount) }
    for item in batch.items {
      var offset = min(resume.received[item.id] ?? 0, item.byteCount)
      while offset < item.byteCount {
        let data = try await read(item, offset, FrameCodec.chunkSize)
        guard !data.isEmpty else { throw PhoneLinkError.unexpected("short read") }
        try await send(Frame(.chunk(ChunkHeader(batchID: batch.batchID, itemID: item.id, offset: offset)), body: data))
        offset += Int64(data.count)
        sent += Int64(data.count)
        progress?(sent, total)
      }
    }
    try await send(Frame(.batchEnd(batchID: batch.batchID)))
    return try await expect(timeout: 60) { if case .batchResult(let r) = $0, r.batchID == batch.batchID { return r }; return nil }.0
  }

  public func close() { link.cancel() }
}

/// iPhone strana: párování a připojení ke spárovanému Macu.
public struct PhoneLink: Sendable {
  public var deviceID: UUID
  public var deviceName: String

  public init(deviceID: UUID, deviceName: String) {
    self.deviceID = deviceID
    self.deviceName = deviceName
  }

  /// Spáruje se s Macem. `onCode` dostane ověřovací kód, který má ukázat i Mac.
  public func pair(invite: PairingInvite, endpoint: NWEndpoint, onCode: @escaping @Sendable (String) -> Void) async throws -> PairedMac {
    guard !invite.isExpired() else { throw PhoneLinkError.rejected(.inviteExpired) }
    let session = PhoneSession(link: LinkConnection(endpoint: endpoint, parameters: LinkTransport.clientParameters(identity: invite.pskIdentity, key: invite.psk)))
    defer { session.close() }
    try await session.open()
    let nonce = LinkCrypto.randomBytes(16)
    try await session.send(Frame(.pairRequest(PairRequest(inviteID: invite.inviteID, phoneID: deviceID, phoneName: deviceName, phoneNonce: nonce))))
    let macNonce = try await session.expect { if case .pairChallenge(let n) = $0 { return n }; return nil }.0
    onCode(LinkCrypto.verificationCode(secret: invite.secret, phoneNonce: nonce, macNonce: macNonce))
    // Mac čeká na potvrzení uživatelem.
    let accepted = try await session.expect(timeout: 120) { if case .pairAccepted(let a) = $0 { return a }; return nil }.0
    guard accepted.macID == invite.macID, accepted.deviceKey.count == 32 else { throw PhoneLinkError.unexpected("mac mismatch") }
    return PairedMac(macID: accepted.macID, macName: accepted.macName, deviceKey: accepted.deviceKey)
  }

  public func connect(to mac: PairedMac, endpoint: NWEndpoint) async throws -> PhoneSession {
    let session = PhoneSession(link: LinkConnection(endpoint: endpoint, parameters: LinkTransport.clientParameters(identity: LinkCrypto.deviceIdentity(deviceID), key: LinkCrypto.devicePSK(mac.deviceKey))))
    do {
      try await session.open()
      try await session.send(Frame(.hello(Hello(deviceID: deviceID, deviceName: deviceName))))
      let nonce = try await session.expect { if case .challenge(let n) = $0 { return n }; return nil }.0
      let proof = LinkCrypto.proof(deviceKey: mac.deviceKey, nonce: nonce, deviceID: deviceID)
      try await session.send(Frame(.hello(Hello(deviceID: deviceID, deviceName: deviceName, proof: proof))))
      let (ready, _) = try await session.expect { m -> (UUID, String)? in
        if case .ready(let id, let name) = m { return (id, name) }
        return nil
      }
      guard ready.0 == mac.macID else { throw PhoneLinkError.unexpected("mac mismatch") }
      session.macName = ready.1
      return session
    } catch {
      session.close()
      throw error
    }
  }
}
