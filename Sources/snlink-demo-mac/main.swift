import AppKit
import CoreImage
import CryptoKit
import Foundation
import Network
import ScreenshotNoteLink

// Demo Mac side for testing with an iPhone. The Mac app takes over the logic, not this file.

struct DemoState: Codable {
  struct Device: Codable { var id: UUID; var name: String; var key: Data }
  struct Session: Codable {
    var id: String; var title: String; var folderID: String?; var subfolderID: String?; var trashed: Bool;
    var updatedAt: Date
  }
  struct Folder: Codable {
    var id: String; var name: String; var parentID: String?; var trashed: Bool; var kind: String? = nil;
    var ownerName: String? = nil; var readOnly: Bool? = nil
  }
  struct Item: Codable, Hashable { var itemID: String; var sha256: Data }

  var macID = UUID()
  var devices: [Device] = []
  var sessions: [Session] = []
  var folders: [Folder] = []
  var openSessionID: String?
  /// Session in the trash → replacement the demo created for it.
  var replacements: [String: String] = [:]
  /// What each session already has, for duplicates.
  var items: [String: [Item]] = [:]
  /// Results of finished batches by "device/batch"; sending again gets the same result.
  var results: [String: BatchResult] = [:]

  init() {}

  // An older state file lacks the new fields.
  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    macID = try c.decode(UUID.self, forKey: .macID)
    devices = try c.decode([Device].self, forKey: .devices)
    sessions = try c.decode([Session].self, forKey: .sessions)
    folders = try c.decode([Folder].self, forKey: .folders)
    openSessionID = try c.decodeIfPresent(String.self, forKey: .openSessionID)
    replacements = try c.decodeIfPresent([String: String].self, forKey: .replacements) ?? [:]
    items = try c.decodeIfPresent([String: [Item]].self, forKey: .items) ?? [:]
    results = try c.decodeIfPresent([String: BatchResult].self, forKey: .results) ?? [:]
  }

  static func seeded() -> DemoState {
    var s = DemoState()
    let app = Folder(id: UUID().uuidString, name: "Mobile app", parentID: nil, trashed: false, kind: "cloud")
    let release = Folder(id: UUID().uuidString, name: "Release 3.2", parentID: app.id, trashed: false, kind: "cloud")
    let qa = Folder(
      id: UUID().uuidString, name: "Bugs", parentID: nil, trashed: false, kind: "team", ownerName: "QA team")
    let archive = Folder(
      id: UUID().uuidString, name: "Archive", parentID: nil, trashed: false, kind: "team", ownerName: "QA team",
      readOnly: true)
    let local = Folder(id: UUID().uuidString, name: "Notes", parentID: nil, trashed: false, kind: "local")
    s.folders = [app, release, qa, archive, local]
    let onboarding = Session(
      id: UUID().uuidString, title: "Onboarding v2", folderID: app.id, subfolderID: release.id, trashed: false,
      updatedAt: Date())
    s.sessions = [
      onboarding,
      Session(
        id: UUID().uuidString, title: "Cart and checkout", folderID: app.id, subfolderID: release.id, trashed: false,
        updatedAt: Date().addingTimeInterval(-86400)),
      Session(
        id: UUID().uuidString, title: "Bugs from testing", folderID: qa.id, trashed: false,
        updatedAt: Date().addingTimeInterval(-172800)),
    ]
    s.openSessionID = onboarding.id
    return s
  }
}

// For the automated test: no Bonjour, no opening Finder and no real shot.
// Line output, also to a file.
setvbuf(stdout, nil, _IOLBF, 0)

let headless = ProcessInfo.processInfo.environment["SNLINK_HEADLESS"] == "1"

final class Demo: @unchecked Sendable {
  struct PendingPair {
    var connection: LinkConnection
    var request: PairRequest
    var inviteID: UUID
    var deviceKey: Data
    var code: String
  }

  struct OpenBatch {
    var device: UUID
    var header: BatchHeader
  }

  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("received")
  let stateURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SNLINK_DIR"] ?? NSHomeDirectory())
    .appendingPathComponent(".snlink-demo.json")
  let q = DispatchQueue(label: "demo.state")
  let macName = Host.current().localizedName ?? "Mac"

  var state: DemoState
  var invite: PairingInvite
  var inviteUsed = false
  var listener: LinkListener?
  var port: NWEndpoint.Port = .any
  var throttle = CaptureThrottle()
  var seriesCounts: [UUID: Int] = [:]
  var seriesSessions: [UUID: String] = [:]
  var pendingPair: PendingPair?
  /// Verified connections → device. Removing a device closes them right away.
  var authed: [ObjectIdentifier: (device: UUID, connection: LinkConnection)] = [:]
  var nonces: [ObjectIdentifier: Data] = [:]
  var batches: [ObjectIdentifier: OpenBatch] = [:]

  init() {
    if let data = try? Data(contentsOf: stateURL), let s = try? JSONDecoder().decode(DemoState.self, from: data) {
      state = s
    } else {
      state = .seeded()
    }
    invite = PairingInvite(macID: state.macID, macName: Host.current().localizedName ?? "Mac")
    save()
  }

  // Device keys are in a file here only for the demo; the Mac app keeps them in the Keychain.
  func save() {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    guard let data = try? e.encode(state) else { return }
    try? data.write(to: stateURL, options: .atomic)
    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: stateURL.path)
  }

  func keys() -> [String: SymmetricKey] {
    var k: [String: SymmetricKey] = [:]
    for d in state.devices { k[LinkCrypto.deviceIdentity(d.id)] = LinkCrypto.devicePSK(d.key) }
    if !inviteUsed && !invite.isExpired() { k[invite.pskIdentity] = invite.psk }
    return k
  }

  /// A new listener with the changed keys on the same port. `ready` is called once it accepts.
  func restartListener(ready: (() -> Void)? = nil) {
    // The port is freed only after the old listener is cancelled.
    if let old = listener {
      listener = nil
      // The old listener keeps a reference to itself until cancelling finishes.
      old.onState = { [weak self] st in
        if case .cancelled = st {
          old.onState = nil
          self?.q.async { self?.startListener(ready: ready) }
        }
      }
      old.cancel()
    } else {
      startListener(ready: ready)
    }
  }

  private func startListener(ready: (() -> Void)?) {
    do {
      let l = try LinkListener(macID: state.macID, macName: macName, keys: keys(), port: port, advertise: !headless)
      var announced = false
      l.onState = { [weak self, weak l] st in
        self?.q.async {
          guard let self else { return }
          if case .ready = st, let p = l?.port {
            if self.port == .any { self.port = p }
            print("listener: port \(p)")
            if !announced { announced = true; ready?() }
          } else {
            print("listener: \(st)")
          }
        }
      }
      l.onConnection = { [weak self] c in self?.attach(c) }
      l.start()
      listener = l
    } catch {
      print("listener failed: \(error)")
    }
  }

  func newInvite() {
    if let p = pendingPair { p.connection.send(Frame(.error(.inviteExpired))); p.connection.cancel() }
    pendingPair = nil
    invite = PairingInvite(macID: state.macID, macName: macName)
    inviteUsed = false
    printInvite()
    restartListener()
  }

  func printInvite() {
    print("\nPairing: scan on the iPhone (valid for 5 minutes)\n")
    printQR(invite.url.absoluteString)
    print(invite.url.absoluteString + "\n")
  }

  func attach(_ c: LinkConnection) {
    let id = ObjectIdentifier(c)
    c.onFrame = { [weak self] f in self?.q.async { self?.handle(f, from: c, id: id) } }
    c.onClose = { [weak self] err in
      self?.q.async {
        guard let self else { return }
        self.authed[id] = nil
        self.nonces[id] = nil
        self.batches[id] = nil
        if let p = self.pendingPair, p.connection === c {
          self.pendingPair = nil
          print("pairing cancelled, the iPhone disconnected")
        }
        print("connection closed \(err.map { "\($0)" } ?? "")")
      }
    }
  }

  func reject(_ c: LinkConnection, _ code: LinkErrorCode) {
    // On a version mismatch the Mac tells its version, so the iPhone knows which app to update.
    c.send(Frame(.error(code, macVersion: code == .versionMismatch ? linkProtocolVersion : nil))) { _ in c.cancel() }
  }

  func handle(_ frame: Frame, from c: LinkConnection, id: ObjectIdentifier) {
    switch frame.message {
    case .pairRequest(let r):
      guard r.inviteID == invite.inviteID else { reject(c, .inviteUsed); return }
      guard !invite.isExpired() else { reject(c, .inviteExpired); return }
      guard !inviteUsed, pendingPair == nil else { reject(c, .inviteUsed); return }
      let macNonce = LinkCrypto.randomBytes(16)
      let ephemeral = Curve25519.KeyAgreement.PrivateKey()
      let macKey = ephemeral.publicKey.rawRepresentation
      guard
        let deviceKey = try? LinkCrypto.deviceKey(
          privateKey: ephemeral, peerKey: r.phoneKey, secret: invite.secret, phoneKey: r.phoneKey, macKey: macKey)
      else {
        reject(c, .malformed); return
      }
      let code = LinkCrypto.verificationCode(
        secret: invite.secret, phoneNonce: r.phoneNonce, macNonce: macNonce, phoneKey: r.phoneKey, macKey: macKey)
      pendingPair = PendingPair(connection: c, request: r, inviteID: invite.inviteID, deviceKey: deviceKey, code: code)
      c.send(Frame(.pairChallenge(macNonce: macNonce, macKey: macKey)))
      print(
        "\nPair \(r.phoneName)? Code: \(code). Confirm with \"y \(code.replacingOccurrences(of: " ", with: ""))\", decline with \"n\"."
      )

    case .pairConfirmed:
      // The demo saves the key right away; the real Mac lets it apply only now.
      print("the iPhone confirmed the code")
      c.send(Frame(.pairFinished))

    case .hello(let h):
      guard h.version == linkProtocolVersion else { reject(c, .versionMismatch); return }
      guard let device = state.devices.first(where: { $0.id == h.deviceID }) else { reject(c, .notPaired); return }
      if let proof = h.proof, let nonce = nonces.removeValue(forKey: id) {
        guard LinkCrypto.verify(proof: proof, deviceKey: device.key, nonce: nonce, deviceID: device.id) else {
          reject(c, .badProof); return
        }
        authed[id] = (device.id, c)
        c.send(Frame(.ready(macID: state.macID, macName: macName)))
        print("connected: \(device.name)")
      } else {
        let nonce = LinkCrypto.randomBytes(16)
        nonces[id] = nonce
        c.send(Frame(.challenge(nonce: nonce)))
      }

    default:
      // The device may have been removed meanwhile.
      guard let device = authed[id]?.device, state.devices.contains(where: { $0.id == device }) else {
        reject(c, .notPaired); return
      }
      handleAuthed(frame, from: c, id: id, device: device)
    }
  }

  func handleAuthed(_ frame: Frame, from c: LinkConnection, id: ObjectIdentifier, device: UUID) {
    switch frame.message {
    case .listDisplays:
      c.send(Frame(.displays(displays())))

    case .listLibrary:
      let sessions = state.sessions.filter { !$0.trashed }.map {
        SessionInfo(
          id: $0.id, title: $0.title, folderID: $0.folderID, subfolderID: $0.subfolderID, updatedAt: $0.updatedAt,
          isOpenOnMac: $0.id == state.openSessionID)
      }
      let folders = state.folders.filter { !$0.trashed }.map {
        FolderInfo(
          id: $0.id, name: $0.name, parentFolderID: $0.parentID,
          kind: $0.kind.flatMap(FolderKind.init(rawValue:)) ?? .local, ownerName: $0.ownerName,
          writable: $0.readOnly != true)
      }
      c.send(Frame(.library(LibrarySnapshot(sessions: sessions, folders: folders))))

    case .capture(let r):
      guard r.target.isWellFormed else { reject(c, .malformed); return }
      guard throttle.allow() else {
        c.send(Frame(.captureResult(CaptureResult(requestID: r.requestID, failure: .tooSoon)))); return
      }
      // The first shot fixes the series target.
      let sid: String
      if let fixed = seriesSessions[r.seriesID], isWritable(fixed) {
        sid = fixed
      } else {
        guard
          let decided = apply(DeliveryResolver.resolve(r.target, in: library()), original: r.target).flatMap(sessionID)
        else {
          c.send(Frame(.captureResult(CaptureResult(requestID: r.requestID, failure: .targetUnavailable)))); return
        }
        sid = decided
        seriesSessions[r.seriesID] = sid
      }
      let n = (seriesCounts[r.seriesID] ?? 0) + 1
      seriesCounts[r.seriesID] = n
      let file = folder(for: sid).appendingPathComponent("remote-\(Int(Date().timeIntervalSince1970 * 1000))-\(n).png")
      let index = displayIndex(r.displayID)
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
      p.arguments = ["-x", "-D", String(index), file.path]
      if headless {
        FileManager.default.createFile(atPath: file.path, contents: Data("placeholder".utf8))
      } else {
        do { try p.run(); p.waitUntilExit() } catch {}
      }
      let ok = (headless || p.terminationStatus == 0) && FileManager.default.fileExists(atPath: file.path)
      c.send(
        Frame(
          .captureResult(
            CaptureResult(requestID: r.requestID, failure: ok ? nil : .noScreenPermission, indexInSeries: n))))
      print(
        ok ? "remote shot \(n) → \(file.lastPathComponent) (not opening yet)" : "shot failed, missing permission?")

    case .finishSeries(let seriesID):
      print("series finished (\(seriesCounts[seriesID] ?? 0) shots), opening the session")
      if let sid = seriesSessions[seriesID] { reveal(folder(for: sid)) }

    case .batchBegin(let h):
      guard h.isValid else { reject(c, .malformed); return }
      // An already delivered batch gets the stored result.
      if let done = state.results[resultKey(device, h.batchID)] { c.send(Frame(.batchResult(done))); return }
      if case .reject(let f) = DeliveryResolver.resolve(h.target, in: library()) {
        c.send(Frame(.batchResult(BatchResult(batchID: h.batchID, sessionID: nil, delivered: 0, failure: f)))); return
      }
      batches[id] = OpenBatch(device: device, header: h)
      var received: [String: Int64] = [:]
      for item in h.items { received[item.id] = min(partSize(device, h.batchID, item), item.byteCount) }
      c.send(Frame(.resume(ResumeState(batchID: h.batchID, received: received))))
      print("batch \(h.batchID.uuidString.prefix(8)): \(h.items.count) items")

    case .chunk(let ch):
      guard let b = batches[id], b.header.batchID == ch.batchID,
        let item = b.header.items.first(where: { $0.id == ch.itemID })
      else {
        reject(c, .malformed); return
      }
      // Only contiguous writes within the announced size.
      let current = partSize(device, ch.batchID, item)
      guard ch.offset == current, ch.offset + Int64(frame.body.count) <= item.byteCount else {
        reject(c, .malformed); return
      }
      let url = partURL(device, ch.batchID, item)
      if !FileManager.default.fileExists(atPath: url.path) {
        FileManager.default.createFile(atPath: url.path, contents: nil)
      }
      do {
        let fh = try FileHandle(forWritingTo: url)
        defer { try? fh.close() }
        try fh.seekToEnd()
        try fh.write(contentsOf: frame.body)
      } catch {
        c.send(Frame(.batchResult(BatchResult(batchID: ch.batchID, sessionID: nil, delivered: 0, failure: .diskFull))))
        batches[id] = nil
      }

    case .batchEnd(let batchID):
      guard let b = batches.removeValue(forKey: id), b.header.batchID == batchID else { reject(c, .malformed); return }
      let result = commit(b)
      c.send(Frame(.batchResult(result)))
      print(
        "batch done: \(result.delivered) new, \(result.skippedDuplicates) duplicates, notices \(result.notices.map(\.rawValue)), failure \(result.failure?.rawValue ?? "-")"
      )
      if result.failure == nil, let sid = result.sessionID { reveal(folder(for: sid)) }

    default:
      break
    }
  }

  /// Verifies all parts, only then decides the target and moves the files.
  func commit(_ b: OpenBatch) -> BatchResult {
    let h = b.header
    for item in h.items {
      let part = partURL(b.device, h.batchID, item)
      guard partSize(b.device, h.batchID, item) == item.byteCount, fileSHA256(part) == item.sha256 else {
        try? FileManager.default.removeItem(at: part)
        return BatchResult(batchID: h.batchID, sessionID: nil, delivered: 0, failure: .checksumMismatch)
      }
    }
    // The target is decided only now; the session may have ended up in the trash during the transfer.
    let decision = DeliveryResolver.resolve(h.target, in: library())
    guard let applied = apply(decision, original: h.target), let sid = sessionID(applied) else {
      if case .reject(let f) = decision {
        return BatchResult(batchID: h.batchID, sessionID: nil, delivered: 0, failure: f)
      }
      return BatchResult(batchID: h.batchID, sessionID: nil, delivered: 0, failure: .internalError)
    }
    var notices: [DeliveryNotice]
    switch applied {
    case .append(_, let n), .create(_, _, _, _, let n): notices = n
    case .reject: notices = []
    }
    var seen = Set(state.items[sid] ?? [])
    var added: [DemoState.Item] = []
    var moved: [URL] = []
    var dupes = 0
    let dir = folder(for: sid)
    for item in h.items.sorted(by: { $0.createdAt < $1.createdAt }) {
      let part = partURL(b.device, h.batchID, item)
      let key = DemoState.Item(itemID: item.id, sha256: item.sha256)
      guard seen.insert(key).inserted else {
        try? FileManager.default.removeItem(at: part)
        dupes += 1
        continue
      }
      // Item ID and fingerprint in the name: different items never share a file.
      let hash = LinkCrypto.sha256(Data(item.id.utf8) + item.sha256).prefix(8).map { String(format: "%02x", $0) }
        .joined()
      let name =
        "\(Int(item.createdAt.timeIntervalSince1970 * 1000))-\(item.kind.rawValue)-\(hash).\(item.fileExtension.lowercased())"
      let dest = dir.appendingPathComponent(name)
      do {
        if FileManager.default.fileExists(atPath: dest.path) { try FileManager.default.removeItem(at: dest) }
        try FileManager.default.moveItem(at: part, to: dest)
        moved.append(dest)
        added.append(key)
      } catch {
        // Nothing is recorded as delivered; the iPhone tries the batch again.
        for url in moved { try? FileManager.default.removeItem(at: url) }
        return BatchResult(batchID: h.batchID, sessionID: nil, delivered: 0, failure: .diskFull)
      }
    }
    if dupes > 0 { notices.append(.duplicatesSkipped) }
    if !h.missingItemIDs.isEmpty { notices.append(.itemsMissingOnPhone) }
    let result = BatchResult(
      batchID: h.batchID, sessionID: sid, delivered: added.count, skippedDuplicates: dupes, notices: notices)
    state.items[sid, default: []].append(contentsOf: added)
    state.results[resultKey(b.device, h.batchID)] = result
    save()
    return result
  }

  func resultKey(_ device: UUID, _ batchID: UUID) -> String { "\(device.uuidString)/\(batchID.uuidString)" }

  func isWritable(_ sessionID: String) -> Bool {
    state.sessions.contains { $0.id == sessionID && !$0.trashed }
  }

  // Applies the session creation decision to the demo state and remembers the replacement for a trashed session.
  func apply(_ decision: DeliveryDecision, original: SessionRef? = nil) -> DeliveryDecision? {
    switch decision {
    case .reject: return nil
    case .append: return decision
    case .create(let id, let title, let folderID, let subfolderID, _):
      if !state.sessions.contains(where: { $0.id == id }) {
        state.sessions.append(
          .init(id: id, title: title, folderID: folderID, subfolderID: subfolderID, trashed: false, updatedAt: Date()))
      }
      if let original, original.id != id { state.replacements[original.id] = id }
      save()
      return decision
    }
  }

  func reveal(_ url: URL) {
    if !headless { NSWorkspace.shared.open(url) }
  }

  func sessionID(_ decision: DeliveryDecision) -> String? {
    switch decision {
    case .append(let id, _), .create(let id, _, _, _, _): return id
    case .reject: return nil
    }
  }

  func library() -> DeliveryLibrary {
    let live = state.folders.filter { !$0.trashed }
    return DeliveryLibrary(
      sessions: state.sessions.map {
        .init(id: $0.id, title: $0.title, folderID: $0.folderID, subfolderID: $0.subfolderID, trashed: $0.trashed)
      },
      liveFolders: Set(live.filter { $0.parentID == nil }.map(\.id)),
      liveSubfolders: Dictionary(uniqueKeysWithValues: live.compactMap { f in f.parentID.map { (f.id, $0) } }),
      replacements: state.replacements,
      readOnlyFolders: Set(state.folders.filter { $0.readOnly == true }.map(\.id)))
  }

  /// Folder name from safe characters only; the session ID decides the path, not the name from the iPhone.
  func folder(for sessionID: String) -> URL {
    let title = state.sessions.first { $0.id == sessionID }?.title ?? "session"
    let safe = String(
      title.unicodeScalars.map {
        CharacterSet.alphanumerics.contains($0) || $0 == " " || $0 == "-" ? Character($0) : "_"
      }.prefix(60))
    let safeID = String(
      sessionID.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || $0 == "-" ? Character($0) : "_" }
        .prefix(64))
    let url = root.appendingPathComponent("\(safe) (\(safeID))", isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  /// Partial part: by device, batch, item and fingerprint. Other content starts from zero.
  func partURL(_ device: UUID, _ batchID: UUID, _ item: ItemHeader) -> URL {
    let dir = root.appendingPathComponent(".parts", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let key =
      Data((device.uuidString + batchID.uuidString + item.id).utf8) + item.sha256
      + withUnsafeBytes(of: item.byteCount.bigEndian) { Data($0) }
    return dir.appendingPathComponent(LinkCrypto.sha256(key).map { String(format: "%02x", $0) }.joined())
  }

  func partSize(_ device: UUID, _ batchID: UUID, _ item: ItemHeader) -> Int64 {
    ((try? FileManager.default.attributesOfItem(atPath: partURL(device, batchID, item).path))?[.size] as? NSNumber)?
      .int64Value ?? 0
  }

  func fileSHA256(_ url: URL) -> Data? {
    guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? fh.close() }
    var hasher = SHA256()
    while let chunk = try? fh.read(upToCount: 1 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
    return Data(hasher.finalize())
  }

  func displays() -> [DisplayInfo] {
    DispatchQueue.main.sync {
      NSScreen.screens.compactMap { s in
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let px = s.frame.size
        return DisplayInfo(
          id: n.uint32Value, name: s.localizedName, width: Int(px.width * s.backingScaleFactor),
          height: Int(px.height * s.backingScaleFactor))
      }
    }
  }

  func displayIndex(_ id: UInt32) -> Int {
    (displays().firstIndex { $0.id == id } ?? 0) + 1
  }

  func command(_ line: String) {
    let parts = line.split(separator: " ", maxSplits: 1).map(String.init)
    switch parts.first ?? "" {
    case "y", "n":
      guard let p = pendingPair else { print("nothing waits for confirmation"); return }
      guard parts.first == "y" else { pendingPair = nil; reject(p.connection, .pairingDeclined); return }
      // The confirmation must name the code shown, not just "the one waiting now".
      guard parts.count == 2,
        parts[1].replacingOccurrences(of: " ", with: "") == p.code.replacingOccurrences(of: " ", with: "")
      else {
        print("type \"y <code>\" with the code from the iPhone"); return
      }
      pendingPair = nil
      // The invite may have expired or been replaced meanwhile.
      guard p.inviteID == invite.inviteID, !invite.isExpired(), !inviteUsed else {
        reject(p.connection, .inviteExpired); print("the invite is no longer valid"); return
      }
      let r = p.request
      state.devices.removeAll { $0.id == r.phoneID }
      state.devices.append(.init(id: r.phoneID, name: r.phoneName, key: p.deviceKey))
      // Connections with the old key of the same iPhone end.
      for (id, a) in authed where a.device == r.phoneID {
        authed[id] = nil
        a.connection.cancel()
      }
      save()
      inviteUsed = true
      // The key applies before the iPhone learns it is paired.
      restartListener { [macID = state.macID, macName] in
        p.connection.send(Frame(.pairAccepted(PairAccepted(macID: macID, macName: macName))))
        print("paired: \(r.phoneName)")
      }
    case "pair":
      newInvite()
    case "list":
      for s in state.sessions { print("\(s.trashed ? "[trash] " : "")\(s.title)  \(s.id)") }
      for d in state.devices { print("iPhone: \(d.name)  \(d.id)") }
    case "trash", "restore":
      guard parts.count == 2, let i = state.sessions.firstIndex(where: { $0.title == parts[1] }) else {
        print("session not found"); return
      }
      state.sessions[i].trashed = parts[0] == "trash"
      save()
      print("\(parts[1]): \(state.sessions[i].trashed ? "in trash" : "restored")")
    case "revoke":
      guard parts.count == 2 else { return }
      let removed = Set(state.devices.filter { $0.name == parts[1] }.map(\.id))
      state.devices.removeAll { removed.contains($0.id) }
      save()
      // Open connections of a removed iPhone end right away.
      for (id, a) in authed where removed.contains(a.device) {
        authed[id] = nil
        a.connection.cancel()
      }
      restartListener()
      print("removed: \(removed.count)")
    default:
      print("commands: y <code> | n | pair | list | trash <name> | restore <name> | revoke <iPhone name>")
    }
  }
}

func printQR(_ text: String) {
  guard let f = CIFilter(name: "CIQRCodeGenerator") else { return }
  f.setValue(Data(text.utf8), forKey: "inputMessage")
  f.setValue("L", forKey: "inputCorrectionLevel")
  guard let img = f.outputImage else { return }
  let ctx = CIContext()
  let w = Int(img.extent.width), h = Int(img.extent.height)
  var px = [UInt8](repeating: 0, count: w * h * 4)
  ctx.render(
    img, toBitmap: &px, rowBytes: w * 4, bounds: img.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
  func dark(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && px[(y * w + x) * 4] < 128 }
  // Two QR rows per terminal line, with a margin.
  for y in stride(from: -2, to: h + 2, by: 2) {
    var line = ""
    for x in -2..<(w + 2) {
      switch (dark(x, y), dark(x, y + 1)) {
      case (true, true): line += " "
      case (true, false): line += "▄"
      case (false, true): line += "▀"
      case (false, false): line += "█"
      }
    }
    print(line)
  }
}

let demo = Demo()
demo.q.sync {
  demo.printInvite()
  demo.restartListener()
}
print("Output goes to \(demo.root.path). Type \"help\" for commands.")
DispatchQueue.global().async {
  while let line = readLine() {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    demo.q.async { demo.command(trimmed) }
  }
  exit(0)
}
NSApplication.shared.setActivationPolicy(.prohibited)
RunLoop.main.run()
