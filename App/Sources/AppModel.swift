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
  /// Ukázka přežije ukončení appky systémem; skončí v Nastavení nebo spárováním Macu.
  @Published var demo = RecordingStore.demoMode {
    didSet { RecordingStore.demoMode = demo }
  }
  @Published var pairedMacs: [PairedMac] = PairedMacStore.load()
  @Published var activeMacID: UUID? = UserDefaults.standard.string(forKey: "activeMac").flatMap(UUID.init(uuidString:))
  {
    didSet {
      UserDefaults.standard.set(activeMacID?.uuidString, forKey: "activeMac")
      // Jiný Mac: staré spojení se zahodí, aby nic neodešlo na předchozí Mac.
      if activeMacID != oldValue { dropSession(); Task { await connectIfPossible() } }
    }
  }
  @Published var discovered: [DiscoveredMac] = []
  @Published var connection: Connection = .noMac
  @Published var displays: [DisplayInfo] = []
  @Published var library = LibrarySnapshot(sessions: [], folders: [])
  @Published var pairingCode: String?
  /// Čeká na odpověď uživatele, jestli kód na iPhonu sedí s Macem.
  var codeAnswer: CheckedContinuation<Bool, Never>?
  var codePrompt: UUID?
  /// Kód už uživatel viděl: další kandidát by ho ukázal znovu, zkoušení končí.
  var codeShown = false
  /// Hláška o nesouhlasu verzí z odkazu pozvánky.
  @Published var versionNotice: String?
  /// Pozvánky, se kterými už proběhl pokus o párování.
  @Published var usedInvites: Set<UUID> = []
  @Published var recording: RecordingState? = AppModel.storedRecording()

  /// Ukázkové nahrávání ze starší verze nepatří do skutečné appky. V ukázce se čte její vlastní soubor.
  static func storedRecording() -> RecordingState? {
    guard let stored = RecordingStore.load() else { return nil }
    if !RecordingStore.demoMode, stored.macID == DemoData.mac.macID { RecordingStore.save(nil); return nil }
    return stored
  }
  /// Synchronizace Live Activity běží po jedné, jinak by vznikly dvě aktivity.
  var liveActivitySync: Task<Void, Never>?
  /// Live Activity při nahrávání; přepínač v Nastavení.
  @Published var liveActivityEnabled = LiveActivityController.enabled {
    didSet {
      UserDefaults.standard.set(liveActivityEnabled, forKey: LiveActivityController.defaultsKey)
      syncLiveActivity()
    }
  }
  /// Název relace na zamčené obrazovce; platí od dalšího nahrávání.
  @Published var lockScreenTitle = LiveActivityController.showsTitle {
    didSet { UserDefaults.standard.set(lockScreenTitle, forKey: LiveActivityController.titleKey) }
  }
  @Published var queue: [QueuedBatch] = FileStore.load("queue.json", as: [QueuedBatch].self) ?? []
  @Published var sendProgress: (sent: Int64, total: Int64)?
  /// Změna znovu postaví navigaci a vrátí na úvod.
  @Published var rootID = UUID()
  /// Požadavek připomínky na otevření nahrávání; HomeView ho převezme a smaže.
  @Published var recordingRoute: RecordingRoute?
  /// Obrazovka nahrávání nebo kontroly je vidět; připomínka ji pak nepřestaví.
  var recordingScreens = 0
  var reviewVisible = false
  /// Odstup dalšího pokusu o připojení po selhání.
  var retryDelay: TimeInterval = 1
  /// Zbývající automatické pokusy; doplní se novým párováním, změnou v síti nebo spojením.
  var retriesLeft = AppModel.maxRetries
  static let maxRetries = 6
  /// Appka je v popředí; dokud je, pokusy o připojení nekončí.
  var isActive = true

  func popToRoot() {
    recordingRoute = nil
    rootID = UUID()
  }

  let deviceID: UUID
  let phone: PhoneLink
  var browser: LinkBrowser?
  var session: PhoneSession?
  /// Zvyšuje se s každým novým nebo zahozeným spojením; starší výsledky po await se zahodí.
  var generation = 0
  var connecting = false
  var flushing = false
  var flushAgain = false
  private var lastShot = CaptureThrottle()

  init() {
    // Exporty z přerušeného odesílání se nenechávají ležet.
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
    // Odesílání přerušené ukončením appky se zkusí znovu.
    for i in queue.indices where queue[i].status == .sending { queue[i].status = .waiting }
    // Starší fronta bez otisku: dávky patří klíči Macu, který je spárovaný teď.
    let unbound = queue.indices.filter { queue[$0].macKeyID == nil }
    for i in unbound { queue[i].macKeyID = keyID(for: queue[i].macID) }
    // Vazba platí hned; po pozdější výměně Macu by se jinak navázala na nový klíč.
    if !unbound.isEmpty { saveQueue() }
    if demo {
      displays = DemoData.displays
      library = DemoData.library
    }
    ReminderCenter.shared.onAction = { [weak self] action in self?.openRecording(review: action == .finish) }
    // Ukončit v Live Activity zapisuje stav mimo model.
    NotificationCenter.default.addObserver(forName: .recordingStoreChanged, object: nil, queue: .main) {
      [weak self] _ in
      MainActor.assumeIsolated { self?.reloadRecording() }
    }
  }

  var activeMac: PairedMac? { pairedMacs.first { $0.macID == activeMacID } }
  /// Key fingerprint of a paired Mac; batches are bound to it.
  func keyID(for macID: UUID) -> String? { pairedMacs.first { $0.macID == macID }?.keyID }
  var isConnected: Bool { demo || connection == .connected }

  // MARK: Vzdálená spoušť

  /// Vrátí nil, když je snímek moc brzy po předchozím. Bez odpovědi Macu vyhodí chybu.
  func capture(displayID: UInt32, seriesID: UUID, target: SessionRef, index: Int = 0, region: CaptureRegion? = nil)
    async throws -> CaptureResult?
  {
    guard lastShot.allow() else { return nil }
    if demo { return CaptureResult(requestID: UUID(), indexInSeries: index + 1) }
    guard let session else { throw PhoneLinkError.timeout }
    let result = try await session.capture(
      CaptureRequest(seriesID: seriesID, displayID: displayID, target: target, region: region))
    // Displej zmizel nebo cíl neplatí: seznamy na iPhonu jsou zastaralé.
    if result.failure == .displayGone || result.failure == .targetUnavailable { await refreshLibrary() }
    return result
  }

  /// Vrátí false, když Mac Dokončit nepřevzal.
  func finishSeries(_ seriesID: UUID) async -> Bool {
    if demo { return true }
    guard let session else { return false }
    do { try await session.finishSeries(seriesID) } catch { return false }
    // Nová relace a příznak otevřené relace přijdou s novou knihovnou; série se resetuje hned.
    Task { await refreshLibrary() }
    return true
  }

  // MARK: Ukázka

  func enterDemo() {
    demo = true
    onboarded = true
    displays = DemoData.displays
    library = DemoData.library
    // Nahrávání ukázky z jejího souboru; skutečné zůstane ve svém.
    recording = Self.storedRecording()
    syncLiveActivity()
    // Otevřené párování nebo Nastavení by zůstaly nahoře; ukázka začne na domovské obrazovce.
    rootID = UUID()
  }

  /// Konec ukázky: zahodí její nahrávání a vrátí skutečný stav.
  /// Po párování zůstane navigace, jinak by zmizelo potvrzení párování.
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

/// Obrazovka, kterou ukázka otevře po spuštění s -SNScreen.
enum DemoScreen: String, Hashable, Identifiable {
  case remote, record, settings
  var id: Self { self }

  static var requested: DemoScreen? {
    let args = ProcessInfo.processInfo.arguments
    guard let i = args.firstIndex(of: "-SNScreen"), i + 1 < args.count else { return nil }
    return DemoScreen(rawValue: args[i + 1])
  }
}

/// Ukázka bez Macu, hlavně pro App Review.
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
