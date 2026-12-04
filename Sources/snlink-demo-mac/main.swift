import AppKit
import CoreImage
import CryptoKit
import Foundation
import Network
import ScreenshotNoteLink

// Ukázková Mac strana pro test s iPhonem. Do Mac appky se převezme logika, ne tento soubor.

struct DemoState: Codable {
  struct Device: Codable { var id: UUID; var name: String; var key: Data }
  struct Session: Codable { var id: UUID; var title: String; var folderID: UUID?; var subfolderID: UUID?; var trashed: Bool; var updatedAt: Date }
  struct Folder: Codable { var id: UUID; var name: String; var parentID: UUID?; var trashed: Bool }

  var macID = UUID()
  var devices: [Device] = []
  var sessions: [Session] = []
  var folders: [Folder] = []
  var openSessionID: UUID?

  static func seeded() -> DemoState {
    var s = DemoState()
    let app = Folder(id: UUID(), name: "Mobilní appka", parentID: nil, trashed: false)
    let release = Folder(id: UUID(), name: "Release 3.2", parentID: app.id, trashed: false)
    let qa = Folder(id: UUID(), name: "Tým QA", parentID: nil, trashed: false)
    s.folders = [app, release, qa]
    let onboarding = Session(id: UUID(), title: "Onboarding v2", folderID: app.id, subfolderID: release.id, trashed: false, updatedAt: Date())
    s.sessions = [
      onboarding,
      Session(id: UUID(), title: "Košík a platba", folderID: app.id, subfolderID: release.id, trashed: false, updatedAt: Date().addingTimeInterval(-86400)),
      Session(id: UUID(), title: "Chyby z testování", folderID: qa.id, trashed: false, updatedAt: Date().addingTimeInterval(-172800)),
    ]
    s.openSessionID = onboarding.id
    return s
  }
}

// Pro automatický test: bez Bonjour, bez otevírání Finderu a bez skutečného snímku.
// Řádkový výstup i do souboru.
setvbuf(stdout, nil, _IOLBF, 0)

let headless = ProcessInfo.processInfo.environment["SNLINK_HEADLESS"] == "1"

final class Demo: @unchecked Sendable {
  let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("received")
  let stateURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SNLINK_DIR"] ?? NSHomeDirectory()).appendingPathComponent(".snlink-demo.json")
  let q = DispatchQueue(label: "demo.state")
  let macName = Host.current().localizedName ?? "Mac"

  var state: DemoState
  var invite: PairingInvite
  var inviteUsed = false
  var listener: LinkListener?
  var throttle = CaptureThrottle()
  var seriesCounts: [UUID: Int] = [:]
  var seriesSessions: [UUID: UUID] = [:]
  var pendingPair: (LinkConnection, PairRequest, Data)?
  var authed: Set<ObjectIdentifier> = []
  var nonces: [ObjectIdentifier: Data] = [:]
  var batches: [UUID: (header: BatchHeader, decision: DeliveryDecision)] = [:]
  var dedupe: [UUID: ItemDeduplicator] = [:]

  init() {
    if let data = try? Data(contentsOf: stateURL), let s = try? JSONDecoder().decode(DemoState.self, from: data) {
      state = s
    } else {
      state = .seeded()
    }
    invite = PairingInvite(macID: state.macID, macName: Host.current().localizedName ?? "Mac")
    save()
  }

  func save() {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys]
    try? e.encode(state).write(to: stateURL, options: .atomic)
  }

  func keys() -> [String: SymmetricKey] {
    var k: [String: SymmetricKey] = [:]
    for d in state.devices { k[LinkCrypto.deviceIdentity(d.id)] = LinkCrypto.devicePSK(d.key) }
    if !inviteUsed && !invite.isExpired() { k[invite.pskIdentity] = invite.psk }
    return k
  }

  func restartListener() {
    listener?.cancel()
    do {
      let l = try LinkListener(macID: state.macID, macName: macName, keys: keys(), advertise: !headless)
      l.onState = { [weak l] state in
        if case .ready = state, let port = l?.port { print("listener: port \(port)") } else { print("listener: \(state)") }
      }
      l.onConnection = { [weak self] c in self?.attach(c) }
      l.start()
      listener = l
    } catch {
      print("listener failed: \(error)")
    }
  }

  func newInvite() {
    invite = PairingInvite(macID: state.macID, macName: macName)
    inviteUsed = false
    printInvite()
    restartListener()
  }

  func printInvite() {
    print("\nPárování: naskenuj v iPhonu (platí 5 minut)\n")
    printQR(invite.url.absoluteString)
    print(invite.url.absoluteString + "\n")
  }

  func attach(_ c: LinkConnection) {
    let id = ObjectIdentifier(c)
    c.onFrame = { [weak self] f in self?.q.async { self?.handle(f, from: c, id: id) } }
    c.onClose = { [weak self] err in self?.q.async { self?.authed.remove(id); print("spojení zavřeno \(err.map { "\($0)" } ?? "")") } }
  }

  func handle(_ frame: Frame, from c: LinkConnection, id: ObjectIdentifier) {
    switch frame.message {
    case .pairRequest(let r):
      guard r.inviteID == invite.inviteID else { c.send(Frame(.error(.inviteUsed))); return }
      guard !invite.isExpired() else { c.send(Frame(.error(.inviteExpired))); return }
      guard !inviteUsed, pendingPair == nil else { c.send(Frame(.error(.inviteUsed))); return }
      let macNonce = LinkCrypto.randomBytes(16)
      pendingPair = (c, r, macNonce)
      c.send(Frame(.pairChallenge(macNonce: macNonce)))
      let code = LinkCrypto.verificationCode(secret: invite.secret, phoneNonce: r.phoneNonce, macNonce: macNonce)
      print("\nSpárovat \(r.phoneName)? Kód: \(code)  [y/n]")

    case .hello(let h):
      guard h.version == linkProtocolVersion else { c.send(Frame(.error(.versionMismatch))); return }
      guard let device = state.devices.first(where: { $0.id == h.deviceID }) else { c.send(Frame(.error(.notPaired))); return }
      if let proof = h.proof, let nonce = nonces[id] {
        guard LinkCrypto.verify(proof: proof, deviceKey: device.key, nonce: nonce, deviceID: device.id) else { c.send(Frame(.error(.badProof))); c.cancel(); return }
        authed.insert(id)
        c.send(Frame(.ready(macID: state.macID, macName: macName)))
        print("připojeno: \(device.name)")
      } else {
        let nonce = LinkCrypto.randomBytes(16)
        nonces[id] = nonce
        c.send(Frame(.challenge(nonce: nonce)))
      }

    default:
      guard authed.contains(id) else { c.send(Frame(.error(.notPaired))); c.cancel(); return }
      handleAuthed(frame, from: c)
    }
  }

  func handleAuthed(_ frame: Frame, from c: LinkConnection) {
    switch frame.message {
    case .listDisplays:
      c.send(Frame(.displays(displays())))

    case .listLibrary:
      let sessions = state.sessions.filter { !$0.trashed }.map {
        SessionInfo(id: $0.id, title: $0.title, folderID: $0.folderID, subfolderID: $0.subfolderID, updatedAt: $0.updatedAt, isOpenOnMac: $0.id == state.openSessionID)
      }
      let folders = state.folders.filter { !$0.trashed }.map { FolderInfo(id: $0.id, name: $0.name, parentFolderID: $0.parentID) }
      c.send(Frame(.library(LibrarySnapshot(sessions: sessions, folders: folders))))

    case .capture(let r):
      guard throttle.allow() else { c.send(Frame(.captureResult(CaptureResult(requestID: r.requestID, failure: .tooSoon)))); return }
      // Cíl série se zafixuje prvním snímkem.
      let sid: UUID
      if let fixed = seriesSessions[r.seriesID] {
        sid = fixed
      } else {
        guard let decided = apply(DeliveryResolver.resolve(r.target, in: library())).flatMap(sessionID) else {
          c.send(Frame(.captureResult(CaptureResult(requestID: r.requestID, failure: .targetUnavailable)))); return
        }
        sid = decided
        seriesSessions[r.seriesID] = sid
      }
      let n = (seriesCounts[r.seriesID] ?? 0) + 1
      seriesCounts[r.seriesID] = n
      let file = folder(for: sid).appendingPathComponent("remote-\(Int(Date().timeIntervalSince1970 * 1000)).png")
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
      c.send(Frame(.captureResult(CaptureResult(requestID: r.requestID, failure: ok ? nil : .noScreenPermission, indexInSeries: n))))
      print(ok ? "vzdálený snímek \(n) → \(file.lastPathComponent) (zatím neotevírám)" : "snímek selhal, chybí oprávnění?")

    case .finishSeries(let seriesID):
      print("série dokončena (\(seriesCounts[seriesID] ?? 0) snímků), otevírám relaci")
      if let sid = seriesSessions[seriesID] { reveal(folder(for: sid)) }

    case .batchBegin(let h):
      guard let decision = apply(DeliveryResolver.resolve(h.target, in: library())) else {
        c.send(Frame(.batchResult(BatchResult(batchID: h.batchID, sessionID: nil, delivered: 0, failure: .unknownSession)))); return
      }
      batches[h.batchID] = (h, decision)
      var received: [String: Int64] = [:]
      for item in h.items { received[item.id] = partSize(h.batchID, item) }
      c.send(Frame(.resume(ResumeState(batchID: h.batchID, received: received))))
      print("dávka \(h.batchID.uuidString.prefix(8)): \(h.items.count) položek → \(decision)")

    case .chunk(let ch):
      guard let b = batches[ch.batchID], let item = b.header.items.first(where: { $0.id == ch.itemID }) else { return }
      let url = partURL(ch.batchID, item)
      if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
      guard let fh = try? FileHandle(forWritingTo: url) else { return }
      try? fh.truncate(atOffset: UInt64(ch.offset))
      try? fh.seek(toOffset: UInt64(ch.offset))
      try? fh.write(contentsOf: frame.body)
      try? fh.close()

    case .batchEnd(let batchID):
      guard let b = batches.removeValue(forKey: batchID) else { return }
      let sid: UUID
      var notices: [DeliveryNotice]
      switch b.decision {
      case .append(let s, let n): sid = s; notices = n
      case .create(let s, _, _, _, let n): sid = s; notices = n
      case .reject(let f): c.send(Frame(.batchResult(BatchResult(batchID: batchID, sessionID: nil, delivered: 0, failure: f)))); return
      }
      var d = dedupe[sid] ?? ItemDeduplicator()
      var delivered = 0, dupes = 0
      for item in b.header.items.sorted(by: { $0.createdAt < $1.createdAt }) {
        let part = partURL(batchID, item)
        guard let data = try? Data(contentsOf: part), LinkCrypto.sha256(data) == item.sha256 else {
          c.send(Frame(.batchResult(BatchResult(batchID: batchID, sessionID: sid, delivered: delivered, failure: .checksumMismatch)))); return
        }
        if d.admit(item) {
          let name = "\(Int(item.createdAt.timeIntervalSince1970 * 1000))-\(item.kind.rawValue).\(item.fileExtension)"
          try? FileManager.default.moveItem(at: part, to: folder(for: sid).appendingPathComponent(name))
          delivered += 1
        } else {
          try? FileManager.default.removeItem(at: part)
          dupes += 1
        }
      }
      dedupe[sid] = d
      if dupes > 0 { notices.append(.duplicatesSkipped) }
      if !b.header.missingItemIDs.isEmpty { notices.append(.itemsMissingOnPhone) }
      c.send(Frame(.batchResult(BatchResult(batchID: batchID, sessionID: sid, delivered: delivered, skippedDuplicates: dupes, notices: notices))))
      print("dávka hotová: \(delivered) nových, \(dupes) duplicit, upozornění \(notices.map(\.rawValue))")
      reveal(folder(for: sid))

    default:
      break
    }
  }

  // Provede rozhodnutí o vytvoření relace v ukázkovém stavu.
  func apply(_ decision: DeliveryDecision) -> DeliveryDecision? {
    switch decision {
    case .reject: return nil
    case .append: return decision
    case .create(let id, let title, let folderID, let subfolderID, _):
      if !state.sessions.contains(where: { $0.id == id }) {
        state.sessions.append(.init(id: id, title: title, folderID: folderID, subfolderID: subfolderID, trashed: false, updatedAt: Date()))
        save()
      }
      return decision
    }
  }

  func reveal(_ url: URL) {
    if !headless { NSWorkspace.shared.open(url) }
  }

  func sessionID(_ decision: DeliveryDecision) -> UUID? {
    switch decision {
    case .append(let id, _), .create(let id, _, _, _, _): return id
    case .reject: return nil
    }
  }

  func library() -> DeliveryLibrary {
    let live = state.folders.filter { !$0.trashed }
    return DeliveryLibrary(
      sessions: state.sessions.map { .init(id: $0.id, title: $0.title, folderID: $0.folderID, subfolderID: $0.subfolderID, trashed: $0.trashed) },
      liveFolders: Set(live.filter { $0.parentID == nil }.map(\.id)),
      liveSubfolders: Dictionary(uniqueKeysWithValues: live.compactMap { f in f.parentID.map { (f.id, $0) } }))
  }

  func folder(for sessionID: UUID) -> URL {
    let title = state.sessions.first { $0.id == sessionID }?.title ?? "relace"
    let url = root.appendingPathComponent("\(title) (\(sessionID.uuidString.prefix(8)))")
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  func partURL(_ batchID: UUID, _ item: ItemHeader) -> URL {
    let dir = root.appendingPathComponent(".parts")
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir.appendingPathComponent(LinkCrypto.sha256(Data((batchID.uuidString + item.id).utf8)).map { String(format: "%02x", $0) }.joined())
  }

  func partSize(_ batchID: UUID, _ item: ItemHeader) -> Int64 {
    ((try? FileManager.default.attributesOfItem(atPath: partURL(batchID, item).path))?[.size] as? NSNumber)?.int64Value ?? 0
  }

  func displays() -> [DisplayInfo] {
    DispatchQueue.main.sync {
      NSScreen.screens.compactMap { s in
        guard let n = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let px = s.frame.size
        return DisplayInfo(id: n.uint32Value, name: s.localizedName, width: Int(px.width * s.backingScaleFactor), height: Int(px.height * s.backingScaleFactor))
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
      guard let (c, r, _) = pendingPair else { print("nic nečeká na potvrzení"); return }
      pendingPair = nil
      guard parts.first == "y" else { c.send(Frame(.error(.pairingDeclined))); return }
      let key = LinkCrypto.randomBytes(32)
      state.devices.removeAll { $0.id == r.phoneID }
      state.devices.append(.init(id: r.phoneID, name: r.phoneName, key: key))
      save()
      inviteUsed = true
      c.send(Frame(.pairAccepted(PairAccepted(macID: state.macID, macName: macName, deviceKey: key)))) { _ in
        self.q.asyncAfter(deadline: .now() + 0.5) { self.restartListener() }
      }
      print("spárováno: \(r.phoneName)")
    case "pair":
      newInvite()
    case "list":
      for s in state.sessions { print("\(s.trashed ? "[koš] " : "")\(s.title)  \(s.id)") }
      for d in state.devices { print("iPhone: \(d.name)  \(d.id)") }
    case "trash", "restore":
      guard parts.count == 2, let i = state.sessions.firstIndex(where: { $0.title == parts[1] }) else { print("relace nenalezena"); return }
      state.sessions[i].trashed = parts[0] == "trash"
      save()
      print("\(parts[1]): \(state.sessions[i].trashed ? "v koši" : "obnoveno")")
    case "revoke":
      guard parts.count == 2 else { return }
      state.devices.removeAll { $0.name == parts[1] }
      save()
      restartListener()
      print("odebráno")
    default:
      print("příkazy: y | n | pair | list | trash <název> | restore <název> | revoke <název iPhonu>")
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
  ctx.render(img, toBitmap: &px, rowBytes: w * 4, bounds: img.extent, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
  func dark(_ x: Int, _ y: Int) -> Bool { x >= 0 && y >= 0 && x < w && y < h && px[(y * w + x) * 4] < 128 }
  // Dva řádky QR na jeden řádek terminálu, s okrajem.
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
print("Výstup jde do \(demo.root.path). Napiš „help“ pro příkazy.")
DispatchQueue.global().async {
  while let line = readLine() {
    let trimmed = line.trimmingCharacters(in: .whitespaces)
    demo.q.async { demo.command(trimmed) }
  }
  exit(0)
}
NSApplication.shared.setActivationPolicy(.prohibited)
RunLoop.main.run()
