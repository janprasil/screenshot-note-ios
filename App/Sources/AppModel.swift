import Network
import Photos
import ScreenshotNoteLink
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
  enum Connection: Equatable {
    case noMac, searching, connecting, connected, unavailable(String)
  }

  @Published var onboarded = UserDefaults.standard.bool(forKey: "onboarded") {
    didSet { UserDefaults.standard.set(onboarded, forKey: "onboarded") }
  }
  @Published var demo = false
  @Published private(set) var pairedMacs: [PairedMac] = PairedMacStore.load()
  @Published var activeMacID: UUID? = UserDefaults.standard.string(forKey: "activeMac").flatMap(UUID.init(uuidString:)) {
    didSet { UserDefaults.standard.set(activeMacID?.uuidString, forKey: "activeMac") }
  }
  @Published private(set) var discovered: [DiscoveredMac] = []
  @Published private(set) var connection: Connection = .noMac
  @Published private(set) var displays: [DisplayInfo] = []
  @Published private(set) var library = LibrarySnapshot(sessions: [], folders: [])
  @Published var pairingCode: String?
  @Published private(set) var recording: RecordingState? = FileStore.load("recording.json", as: RecordingState.self)
  @Published private(set) var queue: [QueuedBatch] = FileStore.load("queue.json", as: [QueuedBatch].self) ?? []
  @Published private(set) var sendProgress: (sent: Int64, total: Int64)?
  /// Změna znovu postaví navigaci a vrátí na úvod.
  @Published var rootID = UUID()

  func popToRoot() { rootID = UUID() }

  let deviceID: UUID
  let phone: PhoneLink
  private var browser: LinkBrowser?
  private var session: PhoneSession?
  private var lastShot = CaptureThrottle()

  init() {
    if let raw = UserDefaults.standard.string(forKey: "deviceID"), let id = UUID(uuidString: raw) {
      deviceID = id
    } else {
      deviceID = UUID()
      UserDefaults.standard.set(deviceID.uuidString, forKey: "deviceID")
    }
    phone = PhoneLink(deviceID: deviceID, deviceName: UIDevice.current.name)
    if activeMacID == nil { activeMacID = pairedMacs.first?.macID }
  }

  var activeMac: PairedMac? { pairedMacs.first { $0.macID == activeMacID } }
  var isConnected: Bool { demo || connection == .connected }

  // MARK: Spojení

  func startBrowsing() {
    guard browser == nil else { return }
    let b = LinkBrowser()
    b.onChange = { [weak self] macs in Task { @MainActor in self?.discoveredChanged(macs) } }
    b.start()
    browser = b
    if activeMac != nil, connection == .noMac { connection = .searching }
  }

  private func discoveredChanged(_ macs: [DiscoveredMac]) {
    discovered = macs
    if session == nil { Task { await connectIfPossible() } }
  }

  func connectIfPossible() async {
    guard !demo, session == nil, let mac = activeMac else { return }
    guard let found = discovered.first(where: { $0.macID == mac.macID }) else {
      connection = .unavailable("Mimo dosah")
      return
    }
    connection = .connecting
    do {
      let s = try await phone.connect(to: mac, endpoint: found.endpoint)
      session = s
      connection = .connected
      displays = try await s.displays()
      library = try await s.library()
      await flushQueue()
    } catch PhoneLinkError.rejected(.notPaired) {
      connection = .unavailable("Mac tento iPhone odebral")
    } catch {
      session = nil
      connection = .unavailable("Screenshot Note na Macu neběží")
    }
  }

  func refreshLibrary() async {
    if demo { library = DemoData.library; displays = DemoData.displays; return }
    guard let session else { return }
    library = (try? await session.library()) ?? library
    displays = (try? await session.displays()) ?? displays
  }

  // MARK: Párování

  func pair(with invite: PairingInvite) async throws {
    startBrowsing()
    let deadline = Date().addingTimeInterval(15)
    while discovered.first(where: { $0.macID == invite.macID }) == nil {
      guard Date() < deadline else { throw PhoneLinkError.timeout }
      try await Task.sleep(nanoseconds: 300_000_000)
    }
    let endpoint = discovered.first { $0.macID == invite.macID }!.endpoint
    let mac = try await phone.pair(invite: invite, endpoint: endpoint) { code in
      Task { @MainActor in self.pairingCode = code }
    }
    pairingCode = nil
    pairedMacs.removeAll { $0.macID == mac.macID }
    pairedMacs.append(mac)
    PairedMacStore.save(pairedMacs)
    activeMacID = mac.macID
    session?.close()
    session = nil
    await connectIfPossible()
  }

  func forget(_ mac: PairedMac) {
    pairedMacs.removeAll { $0.macID == mac.macID }
    PairedMacStore.save(pairedMacs)
    if activeMacID == mac.macID {
      activeMacID = pairedMacs.first?.macID
      session?.close()
      session = nil
      connection = activeMacID == nil ? .noMac : .searching
    }
  }

  // MARK: Vzdálená spoušť

  /// Vrátí nil, když je snímek moc brzy po předchozím.
  func capture(displayID: UInt32, seriesID: UUID, target: SessionRef) async -> CaptureResult? {
    guard lastShot.allow() else { return nil }
    if demo { return CaptureResult(requestID: UUID(), indexInSeries: 1) }
    guard let session else { return CaptureResult(requestID: UUID(), failure: .targetUnavailable) }
    return try? await session.capture(CaptureRequest(seriesID: seriesID, displayID: displayID, target: target))
  }

  func finishSeries(_ seriesID: UUID) async {
    try? await session?.finishSeries(seriesID)
  }

  // MARK: Nahrávání

  func startRecording(target: SessionRef, title: String) {
    guard let mac = activeMac ?? (demo ? DemoData.mac : nil) else { return }
    recording = RecordingState(startedAt: Date(), macID: mac.macID, target: target, targetTitle: title)
    FileStore.save(recording, as: "recording.json")
  }

  func cancelRecording() {
    recording = nil
    FileStore.save(Optional<RecordingState>.none, as: "recording.json")
  }

  func capturesSinceStart() -> [PHAsset] {
    guard let recording else { return [] }
    return CaptureLibrary.captures(from: recording.startedAt, to: Date())
  }

  /// Ukončí nahrávání a zařadí vybrané položky do fronty.
  func finishRecording(sending assets: [PHAsset]) {
    guard let recording else { return }
    if !assets.isEmpty {
      queue.append(QueuedBatch(id: UUID(), macID: recording.macID, target: recording.target, targetTitle: recording.targetTitle, assetIDs: assets.map(\.localIdentifier), createdAt: Date()))
      saveQueue()
    }
    cancelRecording()
    Task { await flushQueue() }
  }

  func flushQueue() async {
    guard !demo, let session, let mac = activeMac else { return }
    for index in queue.indices where queue[index].status == .waiting && queue[index].macID == mac.macID {
      queue[index].status = .sending
      let batch = queue[index]
      do {
        let result = try await send(batch, over: session)
        if let i = queue.firstIndex(where: { $0.id == batch.id }) {
          queue[i].result = result
          // Neznámá relace: uživatel vybere jinou, dávka zůstane.
          queue[i].status = result.failure == nil ? .delivered : .failed
        }
      } catch {
        if let i = queue.firstIndex(where: { $0.id == batch.id }) { queue[i].status = .waiting }
        saveQueue()
        return
      }
      saveQueue()
    }
    sendProgress = nil
  }

  private func send(_ batch: QueuedBatch, over session: PhoneSession) async throws -> BatchResult {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(batch.id.uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let found = CaptureLibrary.assets(withIDs: batch.assetIDs)
    var files: [String: URL] = [:]
    var items: [ItemHeader] = []
    var missing: [String] = []
    for id in batch.assetIDs {
      guard let asset = found[id], let (url, header) = try? await CaptureLibrary.export(asset, to: tmp) else {
        missing.append(id)
        continue
      }
      files[id] = url
      items.append(header)
    }
    let header = BatchHeader(batchID: batch.id, target: batch.target, items: items, missingItemIDs: missing)
    return try await session.send(batch: header, read: { item, offset, size in
      let h = try FileHandle(forReadingFrom: files[item.id]!)
      defer { try? h.close() }
      try h.seek(toOffset: UInt64(offset))
      return try h.read(upToCount: size) ?? Data()
    }, progress: { sent, total in
      Task { @MainActor in self.sendProgress = (sent, total) }
    })
  }

  func clearDelivered() {
    queue.removeAll { $0.status == .delivered }
    saveQueue()
  }

  private func saveQueue() { FileStore.save(queue, as: "queue.json") }

  // MARK: Ukázka

  func enterDemo() {
    demo = true
    onboarded = true
    displays = DemoData.displays
    library = DemoData.library
  }
}

/// Ukázka bez Macu, hlavně pro App Review.
enum DemoData {
  static let mac = PairedMac(macID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, macName: "Ukázkový Mac", deviceKey: Data(count: 32))
  static let displays = [
    DisplayInfo(id: 1, name: "Vestavěný displej", width: 3024, height: 1964),
    DisplayInfo(id: 2, name: "Externí monitor", width: 3840, height: 2160),
  ]
  static let folderApp = UUID()
  static let library = LibrarySnapshot(
    sessions: [
      SessionInfo(id: UUID(), title: "Onboarding v2", folderID: folderApp, updatedAt: Date(), isOpenOnMac: true),
      SessionInfo(id: UUID(), title: "Košík a platba", folderID: folderApp, updatedAt: Date().addingTimeInterval(-86400)),
    ],
    folders: [FolderInfo(id: folderApp, name: "Mobilní appka")])
}
