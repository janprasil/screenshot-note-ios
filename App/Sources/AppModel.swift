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
  /// The demo survives the system ending the app; it ends in Settings or by pairing a Mac.
  @Published var demo = RecordingStore.demoMode {
    didSet { RecordingStore.demoMode = demo }
  }
  @Published var pairedMacs: [PairedMac] = PairedMacStore.load()
  @Published var activeMacID: UUID? = UserDefaults.standard.string(forKey: "activeMac").flatMap(UUID.init(uuidString:))
  {
    didSet {
      UserDefaults.standard.set(activeMacID?.uuidString, forKey: "activeMac")
      // Another Mac: the old connection is dropped so nothing goes to the previous Mac.
      if activeMacID != oldValue { dropSession(); Task { await connectIfPossible() } }
    }
  }
  @Published var discovered: [DiscoveredMac] = []
  @Published var connection: Connection = .noMac
  @Published var displays: [DisplayInfo] = []
  @Published var library = LibrarySnapshot(sessions: [], folders: [])
  @Published var pairingCode: String?
  /// Waits for the user's answer whether the code on the iPhone matches the Mac.
  var codeAnswer: CheckedContinuation<Bool, Never>?
  var codePrompt: UUID?
  /// The user has seen the code: another candidate would show it again, so trying stops.
  var codeShown = false
  /// Version mismatch message from the invite link.
  @Published var versionNotice: String?
  /// Invites already used for a pairing attempt.
  @Published var usedInvites: Set<UUID> = []
  @Published var recording: RecordingState? = AppModel.storedRecording()

  /// A demo recording from an older version does not belong in the real app. The demo reads its own file.
  static func storedRecording() -> RecordingState? {
    guard let stored = RecordingStore.load() else { return nil }
    if !RecordingStore.demoMode, stored.macID == DemoData.mac.macID { RecordingStore.save(nil); return nil }
    return stored
  }
  /// Live Activity syncs run one at a time, otherwise two activities would appear.
  var liveActivitySync: Task<Void, Never>?
  /// Live Activity while recording; a toggle in Settings.
  @Published var liveActivityEnabled = LiveActivityController.enabled {
    didSet {
      UserDefaults.standard.set(liveActivityEnabled, forKey: LiveActivityController.defaultsKey)
      syncLiveActivity()
    }
  }
  /// Session name on the Lock Screen; applies from the next recording.
  @Published var lockScreenTitle = LiveActivityController.showsTitle {
    didSet { UserDefaults.standard.set(lockScreenTitle, forKey: LiveActivityController.titleKey) }
  }
  @Published var queue: [QueuedBatch] = FileStore.load("queue.json", as: [QueuedBatch].self) ?? []
  @Published var savedRecordings: [SavedRecording] =
    FileStore.load("saved-recordings.json", as: [SavedRecording].self) ?? []
  @Published var sendProgress: (sent: Int64, total: Int64)?
  /// A change rebuilds the navigation and returns to the start.
  @Published var rootID = UUID()
  /// A reminder's request to open the recording; HomeView takes it and clears it.
  @Published var recordingRoute: RecordingRoute?
  /// The recording or review screen is visible; a reminder does not rebuild it then.
  var recordingScreens = 0
  var reviewVisible = false
  /// Delay of the next connection attempt after a failure.
  var retryDelay: TimeInterval = 1
  /// Automatic attempts left; refilled by a new pairing, a network change or a connection.
  var retriesLeft = AppModel.maxRetries
  static let maxRetries = 6
  /// The app is in the foreground; while it is, connection attempts do not stop.
  var isActive = true

  func popToRoot() {
    recordingRoute = nil
    rootID = UUID()
  }

  let deviceID: UUID
  let phone: PhoneLink
  var browser: LinkBrowser?
  var session: PhoneSession?
  /// Grows with every new or dropped connection; older results after await are dropped.
  var generation = 0
  var connecting = false
  var flushing = false
  var flushAgain = false
  private var lastShot = CaptureThrottle()

  init() {
    // Exports from an interrupted send are not left lying around.
    if let leftovers = try? FileManager.default.contentsOfDirectory(
      at: FileManager.default.temporaryDirectory, includingPropertiesForKeys: nil)
    {
      for url in leftovers where UUID(uuidString: url.lastPathComponent) != nil {
        try? FileManager.default.removeItem(at: url)
      }
    }
    if let raw = UserDefaults.standard.string(forKey: "deviceID"), let id = UUID(uuidString: raw) {
      deviceID = id
    } else {
      deviceID = UUID()
      UserDefaults.standard.set(deviceID.uuidString, forKey: "deviceID")
    }
    phone = PhoneLink(deviceID: deviceID, deviceName: UIDevice.current.name)
    if activeMacID == nil { activeMacID = pairedMacs.first?.macID }
    // A send interrupted by the app ending is tried again.
    for i in queue.indices where queue[i].status == .sending { queue[i].status = .waiting }
    // Older queue without a fingerprint: batches belong to the key of the Mac paired now.
    let unbound = queue.indices.filter { queue[$0].macKeyID == nil }
    for i in unbound { queue[i].macKeyID = keyID(for: queue[i].macID) }
    // The binding applies right away; otherwise a later Mac swap would bind it to the new key.
    if !unbound.isEmpty { saveQueue() }
    if demo {
      displays = DemoData.displays
      library = DemoData.library
    }
    ReminderCenter.shared.onAction = { [weak self] action in self?.openRecording(review: action == .finish) }
    // Stop in the Live Activity writes the state outside the model.
    NotificationCenter.default.addObserver(forName: .recordingStoreChanged, object: nil, queue: .main) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.reloadRecording() }
    }
  }

  var activeMac: PairedMac? { activeMacID.flatMap(pairedMac) }
  func pairedMac(_ macID: UUID) -> PairedMac? { pairedMacs.first { $0.macID == macID } }
  /// Key fingerprint of a paired Mac; batches are bound to it.
  func keyID(for macID: UUID) -> String? { pairedMac(macID)?.keyID }
  var isConnected: Bool { demo || connection == .connected }

  // MARK: Remote trigger

  /// Returns nil when the shot comes too soon after the previous one. Throws without an answer from the Mac.
  func capture(displayID: UInt32, seriesID: UUID, target: SessionRef, index: Int = 0, region: CaptureRegion? = nil)
    async throws -> CaptureResult?
  {
    guard lastShot.allow() else { return nil }
    if demo { return CaptureResult(requestID: UUID(), indexInSeries: index + 1) }
    guard let session else { throw PhoneLinkError.timeout }
    let result = try await session.capture(
      CaptureRequest(seriesID: seriesID, displayID: displayID, target: target, region: region))
    // The display disappeared or the target is invalid: the lists on the iPhone are stale.
    if result.failure == .displayGone || result.failure == .targetUnavailable { await refreshLibrary() }
    return result
  }

  /// Returns false when the Mac did not accept Finish.
  func finishSeries(_ seriesID: UUID) async -> Bool {
    if demo { return true }
    guard let session else { return false }
    do { try await session.finishSeries(seriesID) } catch { return false }
    // The new session and the open-session flag come with the new library; the series resets right away.
    Task { await refreshLibrary() }
    return true
  }

  // MARK: Demo

  func enterDemo() {
    demo = true
    onboarded = true
    displays = DemoData.displays
    library = DemoData.library
    // Demo recording from its own file; the real one stays in its file.
    recording = Self.storedRecording()
    syncLiveActivity()
    // Open pairing or Settings would stay on top; the demo starts on the home screen.
    rootID = UUID()
  }

  /// End of the demo: drops its recording and restores the real state.
  /// After pairing the navigation stays, otherwise the pairing confirmation would disappear.
  func exitDemo(resetNavigation: Bool = true) {
    guard demo else { return }
    RecordingStore.save(nil)
    demo = false
    recording = Self.storedRecording()
    recordingRoute = nil
    displays = []
    library = LibrarySnapshot(sessions: [], folders: [])
    syncLiveActivity()
    if resetNavigation { rootID = UUID() }
    startBrowsing()
    Task { await connectIfPossible() }
  }
}

enum RecordingRoute: Hashable, Identifiable {
  case recording, review
  var id: Self { self }
}

/// Screen the demo opens when launched with -SNScreen.
enum DemoScreen: String, Hashable, Identifiable {
  case remote, record, settings
  var id: Self { self }

  static var requested: DemoScreen? {
    let args = ProcessInfo.processInfo.arguments
    guard let i = args.firstIndex(of: "-SNScreen"), i + 1 < args.count else { return nil }
    return DemoScreen(rawValue: args[i + 1])
  }
}

/// Demo without a Mac, mainly for App Review.
enum DemoData {
  static let mac = PairedMac(
    macID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
    macName: String(localized: "demo.demoMac", defaultValue: "Demo Mac"),
    deviceKey: Data(count: 32))
  static let displays = [
    DisplayInfo(
      id: 1, name: String(localized: "demo.builtDisplay", defaultValue: "Built-in display"), width: 3024, height: 1964),
    DisplayInfo(
      id: 2, name: String(localized: "demo.externalDisplay", defaultValue: "External display"), width: 3840,
      height: 2160),
  ]
  static let folderApp = UUID().uuidString
  static let library = LibrarySnapshot(
    sessions: [
      SessionInfo(
        id: UUID().uuidString, title: String(localized: "common.onboardingV2", defaultValue: "Onboarding v2"),
        folderID: folderApp, updatedAt: Date(),
        isOpenOnMac: true),
      SessionInfo(
        id: UUID().uuidString, title: String(localized: "demo.cartCheckout", defaultValue: "Cart and checkout"),
        folderID: folderApp,
        updatedAt: Date().addingTimeInterval(-86400)),
    ],
    folders: [
      FolderInfo(id: folderApp, name: String(localized: "demo.mobileApp", defaultValue: "Mobile app"), kind: .cloud),
      FolderInfo(
        id: UUID().uuidString, name: String(localized: "demo.bugs", defaultValue: "Bugs"), kind: .team,
        ownerName: String(localized: "demo.qaTeam", defaultValue: "QA team")),
      FolderInfo(id: UUID().uuidString, name: String(localized: "demo.notes", defaultValue: "Notes"), kind: .local),
    ])
}
