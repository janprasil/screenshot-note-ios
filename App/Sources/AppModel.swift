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
  @Published private(set) var pairedMacs: [PairedMac] = PairedMacStore.load()
  @Published var activeMacID: UUID? = UserDefaults.standard.string(forKey: "activeMac").flatMap(UUID.init(uuidString:))
  {
    didSet {
      UserDefaults.standard.set(activeMacID?.uuidString, forKey: "activeMac")
      // Jiný Mac: staré spojení se zahodí, aby nic neodešlo na předchozí Mac.
      if activeMacID != oldValue { dropSession(); Task { await connectIfPossible() } }
    }
  }
  @Published private(set) var discovered: [DiscoveredMac] = []
  @Published private(set) var connection: Connection = .noMac
  @Published private(set) var displays: [DisplayInfo] = []
  @Published private(set) var library = LibrarySnapshot(sessions: [], folders: [])
  @Published var pairingCode: String?
  /// Čeká na odpověď uživatele, jestli kód na iPhonu sedí s Macem.
  private var codeAnswer: CheckedContinuation<Bool, Never>?
  private var codePrompt: UUID?
  /// Kód už uživatel viděl: další kandidát by ho ukázal znovu, zkoušení končí.
  private var codeShown = false
  /// Hláška o nesouhlasu verzí z odkazu pozvánky.
  @Published var versionNotice: String?
  /// Pozvánky, se kterými už proběhl pokus o párování.
  @Published private(set) var usedInvites: Set<UUID> = []
  @Published private(set) var recording: RecordingState? = AppModel.storedRecording()

  /// Ukázkové nahrávání ze starší verze nepatří do skutečné appky. V ukázce se čte její vlastní soubor.
  private static func storedRecording() -> RecordingState? {
    guard let stored = RecordingStore.load() else { return nil }
    if !RecordingStore.demoMode, stored.macID == DemoData.mac.macID { RecordingStore.save(nil); return nil }
    return stored
  }
  /// Synchronizace Live Activity běží po jedné, jinak by vznikly dvě aktivity.
  private var liveActivitySync: Task<Void, Never>?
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
  @Published private(set) var queue: [QueuedBatch] = FileStore.load("queue.json", as: [QueuedBatch].self) ?? []
  @Published private(set) var sendProgress: (sent: Int64, total: Int64)?
  /// Změna znovu postaví navigaci a vrátí na úvod.
  @Published var rootID = UUID()
  /// Požadavek připomínky na otevření nahrávání; HomeView ho převezme a smaže.
  @Published var recordingRoute: RecordingRoute?
  /// Obrazovka nahrávání nebo kontroly je vidět; připomínka ji pak nepřestaví.
  var recordingScreens = 0
  var reviewVisible = false
  /// Odstup dalšího pokusu o připojení po selhání.
  private var retryDelay: TimeInterval = 1
  /// Zbývající automatické pokusy; doplní se novým párováním, změnou v síti nebo spojením.
  private var retriesLeft = AppModel.maxRetries
  private static let maxRetries = 6
  /// Appka je v popředí; dokud je, pokusy o připojení nekončí.
  private var isActive = true
  /// Selhání TLS za sebou; jedno může být jen ořezané spojení.

  func popToRoot() {
    recordingRoute = nil
    rootID = UUID()
  }

  let deviceID: UUID
  let phone: PhoneLink
  private var browser: LinkBrowser?
  private var session: PhoneSession?
  /// Zvyšuje se s každým novým nebo zahozeným spojením; starší výsledky po await se zahodí.
  private var generation = 0
  private var connecting = false
  private var flushing = false
  private var flushAgain = false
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
    for i in unbound { queue[i].macKeyID = pairedMacs.first { $0.macID == queue[i].macID }?.keyID }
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
    resetRetries()
    if session == nil { Task { await connectIfPossible() } }
  }

  private func dropSession() {
    generation += 1
    resetRetries()
    session?.close()
    session = nil
    connecting = false
    displays = []
    library = LibrarySnapshot(sessions: [], folders: [])
    connection = activeMac == nil ? .noMac : .searching
  }

  func connectIfPossible() async {
    guard !demo, session == nil, !connecting, let mac = activeMac else { return }
    // I služba s jinou ohlášenou verzí se zkusí: verze z Bonjour není ověřená, rozhodne odpověď Macu po TLS.
    let found = PairingTrust.candidates(for: mac.macID, in: discovered)
    guard !found.isEmpty else {
      connection = .unavailable(String(localized: "Mimo dosah"))
      return
    }
    connecting = true
    generation += 1
    let gen = generation
    connection = .connecting
    do {
      let s = try await phone.connect(to: mac, candidates: found.map(\.endpoint))
      // Mezitím se změnil Mac nebo se spojení zahodilo.
      guard gen == generation, s.macID == activeMacID else { s.close(); return }
      connecting = false
      session = s
      connection = .connected
      resetRetries()
      s.onClosed { [weak self] _ in
        Task { @MainActor in self?.sessionClosed(gen) }
      }
      let d = try await s.displays()
      let l = try await s.library()
      guard gen == generation else { return }
      displays = d
      library = l
      await flushQueue()
    } catch PhoneLinkError.rejected(.notPaired) {
      guard gen == generation else { return }
      connecting = false
      connection = .unavailable(String(localized: "Mac tento iPhone odebral"))
    } catch PhoneLinkError.outdated(let outdated) {
      guard gen == generation else { return }
      connecting = false
      session?.close()
      session = nil
      connection = .unavailable(outdated.message)
    } catch PhoneLinkError.rejected(.badProof) {
      guard gen == generation else { return }
      connecting = false
      connection = .unavailable(String(localized: "Mac tento iPhone odebral"))
    } catch {
      guard gen == generation else { return }
      connecting = false
      session?.close()
      session = nil
      switch error.linkDisposition {
      case .cancelled: return
      case .terminal:
        // Jiné ověřené odmítnutí než odebrání: opakování nepomůže.
        switch error as? PhoneLinkError {
        case .rejected(let code)?: connection = .unavailable(code.message)
        case .outdated(let outdated)?: connection = .unavailable(outdated.message)
        default: connection = .unavailable(String(localized: "Screenshot Note na Macu neběží"))
        }
        return
      case .tryNextCandidate, .unverifiedTLS: break
      }
      // Selhání TLS neříká, kdo odmítl: Mac, který iPhone nezná, nebo cizí služba se stejným ID. Zkouší se dál.
      if error.linkDisposition == .unverifiedTLS {
        connection = .unavailable(
          String(localized: "Mac se nepodařilo ověřit. Pokud jsi iPhone na Macu odebral, spáruj ho znovu."))
      } else {
        connection = .unavailable(String(localized: "Screenshot Note na Macu neběží"))
      }
      scheduleRetry(gen)
    }
  }

  /// Návrat do appky: Bonjour mohl zastarat, hledání a připojení začnou znovu.
  func becameActive() async {
    isActive = true
    guard !demo, onboarded else { return }
    resetRetries()
    if session == nil {
      browser?.cancel()
      browser = nil
      // Starý výsledek může ukazovat na mrtvý endpoint; připojí se až nový nález.
      discovered = []
      startBrowsing()
      await connectIfPossible()
    } else {
      await refreshLibrary()
    }
  }

  func becameInactive() { isActive = false }

  /// Krátké přerušení: pokusy o připojení zase poběží bez omezení.
  func becameActiveQuietly() { isActive = true }

  /// Jen seznam displejů; obrazovka Vyfotit Mac ho obnovuje průběžně.
  func refreshDisplays() async {
    if demo { displays = DemoData.displays; return }
    guard let session else { return }
    let gen = generation
    guard let d = try? await session.displays(), gen == generation else { return }
    displays = d
  }

  private func resetRetries() {
    retryDelay = 1
    retriesLeft = Self.maxRetries
  }

  /// Ruční pokus obnoví i automatické opakování.
  func retryConnect() async {
    resetRetries()
    await connectIfPossible()
  }

  /// Další pokus o připojení s rostoucím odstupem; Mac třeba právě restartuje listener.
  private func scheduleRetry(_ gen: Int) {
    // Po vyčerpání pokusů zkouší dál po 30 s, dokud je appka v popředí.
    guard retriesLeft > 0 || isActive else { return }
    retriesLeft = max(retriesLeft - 1, 0)
    let delay = retryDelay
    retryDelay = min(retryDelay * 2, 30)
    Task {
      try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
      if gen == generation { await connectIfPossible() }
    }
  }

  private func sessionClosed(_ gen: Int) {
    guard gen == generation else { return }
    session = nil
    connection = .unavailable(String(localized: "Spojení s Macem se přerušilo"))
    // Krátce počká a zkusí se připojit znovu.
    Task {
      try? await Task.sleep(nanoseconds: 2_000_000_000)
      if gen == generation { await connectIfPossible() }
    }
  }

  func refreshLibrary() async {
    if demo { library = DemoData.library; displays = DemoData.displays; return }
    guard let session else { return }
    let gen = generation
    let l = try? await session.library()
    let d = try? await session.displays()
    // Odpověď od Macu, který už není aktivní, se zahodí.
    guard gen == generation else { return }
    library = l ?? library
    displays = d ?? displays
  }

  /// Jen knihovna, bez náhledů displejů; obrazovka Vyfotit Mac ji obnovuje průběžně.
  func refreshLibraryOnly() async {
    if demo { library = DemoData.library; return }
    guard let session else { return }
    let gen = generation
    guard let l = try? await session.library(), gen == generation else { return }
    if l != library { library = l }
  }

  // MARK: Párování

  /// Spáruje iPhone s Macem z pozvánky. Mac se stejným ID nahradí jen s `allowReplace`; nový Mac se aktivním stane,
  /// jen když žádný aktivní není. Klíč se uloží až po potvrzení kódu na iPhonu i na Macu.
  @discardableResult func pair(with invite: PairingInvite, allowReplace: Bool) async throws -> PairedMac {
    if PairingTrust.existing(for: invite, in: pairedMacs) != nil && !allowReplace {
      throw PhoneLinkError.rejected(.pairingDeclined)
    }
    // Kód patří jen k tomuto pokusu.
    pairingCode = nil
    codeShown = false
    defer { pairingCode = nil; answerCode(false) }
    usedInvites.insert(invite.inviteID)
    startBrowsing()
    // Podvržená služba se stejným ID neprojde TLS s tajemstvím pozvánky; zkusí se další, i nalezená až během pokusu.
    let deadline = Date().addingTimeInterval(LinkTiming.pairDiscoveryTimeout)
    var tried: Set<NWEndpoint> = []
    var mac: PairedMac?
    var last: Error = PhoneLinkError.timeout
    do {
      while mac == nil {
        // Každá nalezená služba se zkusí, i když pokus o pomalý podvrh přesáhne termín hledání. Počet je omezený,
        // aby stále nové podvrhy párování neprotáhly až do vypršení pozvánky.
        guard tried.count < PairingTrust.maxPairingCandidates,
          let found = PairingTrust.candidates(for: invite.macID, in: discovered).first(where: {
            !tried.contains($0.endpoint)
          })
        else {
          guard Date() < deadline else { throw last }
          try await Task.sleep(nanoseconds: 300_000_000)
          continue
        }
        tried.insert(found.endpoint)
        do {
          mac = try await phone.pair(invite: invite, endpoint: found.endpoint) { code in await self.askCode(code) }
        } catch let error where !codeShown && error.linkDisposition.triesNext {
          // Po zobrazení kódu už jde o skutečný Mac a rozhodnutí uživatele; nic dalšího se nezkouší.
          last = error
        }
      }
    } catch let error where !codeShown && (error.linkDisposition.triesNext || error.linkDisposition == .cancelled) {
      // Žádná služba pozvánku neověřila: stejný kód jde zkusit znovu.
      usedInvites.remove(invite.inviteID)
      throw error
    }
    guard let mac else { throw last }
    let result = PairingTrust.apply(mac, to: pairedMacs, active: activeMacID, allowReplace: allowReplace)
    guard result.saved else { throw PhoneLinkError.rejected(.pairingDeclined) }
    pairedMacs = result.paired
    PairedMacStore.save(pairedMacs)
    // Skutečný Mac ukázku ukončí.
    exitDemo(resetNavigation: false)
    // Dávky pro nahrazený klíč nikam neodejdou; uživatel je uvidí ve frontě.
    if activeMacID == mac.macID { dropSession() } else if result.active != activeMacID { activeMacID = result.active }
    // Párování je hotové hned; Mac po něm restartuje listener, připojení doběhne na pozadí.
    resetRetries()
    Task { await connectIfPossible() }
    return mac
  }

  /// Ukáže kód a počká, až ho uživatel na iPhonu potvrdí nebo odmítne; zrušené párování dotaz zavře.
  private func askCode(_ code: String) async -> Bool {
    let prompt = UUID()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { c in
        answerCode(false)
        codeAnswer = c
        codePrompt = prompt
        codeShown = true
        pairingCode = code
      }
    } onCancel: {
      // Zavře jen svůj dotaz, ne novější.
      Task { @MainActor [weak self] in
        guard let self, self.codePrompt == prompt else { return }
        self.pairingCode = nil
        self.answerCode(false)
      }
    }
  }

  /// Odpověď z obrazovky párování: kód na iPhonu sedí s Macem.
  func answerCode(_ matches: Bool) {
    let c = codeAnswer
    codeAnswer = nil
    c?.resume(returning: matches)
  }

  /// `clearQueue` smaže dávky, které se právě neposílají. Bez něj fronta zůstane:
  /// po novém spárování téhož Macu (stejný klíč) dávky odejdou.
  func forget(_ mac: PairedMac, clearQueue: Bool = false) {
    pairedMacs.removeAll { $0.macID == mac.macID }
    PairedMacStore.save(pairedMacs)
    if activeMacID == mac.macID { activeMacID = pairedMacs.first?.macID }
    if clearQueue {
      queue.removeAll { $0.status != .sending }
      saveQueue()
    }
    // Rozpracovaná série odebraného Macu už nemá kam jít.
    if FileStore.load(RemoteSeriesState.file, as: RemoteSeriesState.self)?.macID == mac.macID {
      FileStore.save(Optional<RemoteSeriesState>.none, as: RemoteSeriesState.file)
    }
  }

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

  // MARK: Nahrávání

  /// Nejvýš o kolik jde začátek nahrávání posunout zpět.
  static let maxRewind: TimeInterval = 3600

  func startRecording(target: SessionRef, title: String, startedAt: Date = Date()) {
    guard let mac = activeMac ?? (demo ? DemoData.mac : nil) else { return }
    let start = max(startedAt, Date().addingTimeInterval(-Self.maxRewind))
    let state = RecordingState(startedAt: start, macID: mac.macID, target: target, targetTitle: title)
    recording = state
    // Ukázka ukládá do vlastního souboru a připomínky neplánuje; o oprávnění se žádá až u prvního nahrávání.
    RecordingStore.save(recording)
    if !demo { Task { await ReminderCenter.shared.schedule(for: state) { [weak self] in self?.recording == state } } }
    syncLiveActivity()
  }

  func cancelRecording() {
    if let recording, !demo { ReminderCenter.shared.cancel(for: recording) }
    recording = nil
    recordingRoute = nil
    // V ukázce se maže jen její soubor, skutečné nahrávání zůstane.
    RecordingStore.save(nil)
    syncLiveActivity()
  }

  /// Nahrávání ukončené v Live Activity běží dál od místa, kde přestalo.
  func resumeRecording() {
    guard var state = recording, state.endedAt != nil else { return }
    state.endedAt = nil
    recording = state
    RecordingStore.save(state)
    if !demo { Task { await ReminderCenter.shared.schedule(for: state) { [weak self] in self?.recording == state } } }
    syncLiveActivity()
  }

  /// Stav ze sdíleného souboru; mohla ho změnit akce z Live Activity.
  func reloadRecording() {
    let stored = Self.storedRecording()
    if stored != recording { recording = stored }
  }

  /// Live Activity podle stavu nahrávání; v ukázce žádná.
  func syncLiveActivity() {
    let previous = liveActivitySync
    liveActivitySync = Task { [weak self] in
      await previous?.value
      // Stav se čte až při běhu, ne při volání.
      guard let self else { return }
      await LiveActivityController.sync(self.recording)
    }
  }

  /// Připomínka nebo Live Activity otevře nahrávání, u ukončeného nebo Dokončit rovnou kontrolu.
  func openRecording(review: Bool) {
    guard recording != nil else { return }
    // Rozdělaná kontrola nebo otevřené nahrávání zůstávají, jak jsou.
    if reviewVisible || (!review && recordingScreens > 0) { return }
    popToRoot()
    // Nová navigace vznikne až po změně rootID.
    Task { @MainActor in self.recordingRoute = review ? .review : .recording }
  }

  func capturesSinceStart() -> [PHAsset] {
    guard let recording else { return [] }
    return CaptureLibrary.captures(from: recording.startedAt, to: recording.endedAt ?? Date())
  }

  /// Ukončí nahrávání a zařadí vybrané položky do fronty.
  func finishRecording(sending assets: [PHAsset]) {
    guard let recording else { return }
    // Ukázka nic nezařazuje; dávka by se po restartu poslala.
    if !assets.isEmpty && !demo {
      queue.append(
        QueuedBatch(
          id: UUID(), macID: recording.macID, target: recording.target, targetTitle: recording.targetTitle,
          assetIDs: assets.map(\.localIdentifier), createdAt: Date(),
          macKeyID: pairedMacs.first { $0.macID == recording.macID }?.keyID))
      saveQueue()
    }
    cancelRecording()
    Task { await flushQueue() }
  }

  /// Posílá čekající dávky po jedné, jen na Mac, pro který vznikly.
  func flushQueue() async {
    guard !demo else { return }
    // Běžící odesílání si nový požadavek vyřídí po skončení.
    guard !flushing else { flushAgain = true; return }
    flushing = true
    defer {
      flushing = false
      sendProgress = nil
      if flushAgain { flushAgain = false; Task { await flushQueue() } }
    }
    var skipped: Set<UUID> = []
    // Dávka odejde jen Macu s klíčem, pro který vznikla (ne jinému Macu se stejným ID).
    while let session, let macID = session.macID, let mac = pairedMacs.first(where: { $0.macID == macID }),
      let batch = queue.first(where: {
        $0.status == .waiting && PairingTrust.deliverable(batchMacID: $0.macID, batchKeyID: $0.macKeyID, to: mac)
          && !skipped.contains($0.id)
      })
    {
      let gen = generation
      if let i = queue.firstIndex(where: { $0.id == batch.id }), queue[i].attemptedOn?.contains(macID) != true {
        queue[i].attemptedOn = (queue[i].attemptedOn ?? []) + [macID]
      }
      setStatus(batch.id, .sending)
      do {
        let result = try await send(batch, over: session)
        if let i = queue.firstIndex(where: { $0.id == batch.id }) {
          queue[i].result = result
          // Neznámá relace: uživatel vybere jinou, dávka zůstane.
          queue[i].status = result.failure == nil ? .delivered : .failed
          saveQueue()
        }
      } catch is ExportError {
        // Export jedné dávky selhal; ostatní pokračují, tahle se zkusí příště.
        setStatus(batch.id, .waiting)
        skipped.insert(batch.id)
        continue
      } catch {
        setStatus(batch.id, .waiting)
        return
      }
      guard gen == generation else { return }
    }
  }

  private func setStatus(_ id: UUID, _ status: QueuedBatch.Status) {
    guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
    queue[i].status = status
    saveQueue()
  }

  private func send(_ batch: QueuedBatch, over session: PhoneSession) async throws -> BatchResult {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(batch.id.uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let found = CaptureLibrary.assets(withIDs: batch.assetIDs)
    var files: [String: URL] = [:]
    var items: [ItemHeader] = []
    var missing: [String] = []
    // Bez plného přístupu nejde poznat smazanou položku od skryté; dávka počká.
    guard CaptureLibrary.access == .full else { throw ExportError.noFullAccess }
    for id in batch.assetIDs {
      // Chybí jen to, co ve Fotkách už není. Chyba exportu (iCloud, místo) nechá dávku ve frontě.
      guard let asset = found[id], CaptureLibrary.kind(of: asset) != nil else {
        missing.append(id)
        continue
      }
      let exported: (URL, ItemHeader)
      do { exported = try await CaptureLibrary.export(asset, to: tmp) } catch is CaptureLibrary.UnsupportedType {
        // Formát, který Mac nepřijme, se vynechá jako chybějící.
        missing.append(id)
        continue
      } catch { throw ExportError.failed }
      let (url, header) = exported
      files[id] = url
      items.append(header)
    }
    let header = BatchHeader(batchID: batch.id, target: batch.target, items: items, missingItemIDs: missing)
    return try await session.send(
      batch: header,
      read: { item, offset, size in
        guard let file = files[item.id], offset >= 0 else { throw PhoneLinkError.unexpected("bad read") }
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(offset))
        return try h.read(upToCount: size) ?? Data()
      },
      progress: { sent, total in
        Task { @MainActor in self.sendProgress = (sent, total) }
      })
  }

  enum ExportError: Error { case noFullAccess, failed }

  /// Mac, se kterým je telefon teď spojený.
  var connectedMac: PairedMac? { connection == .connected ? activeMac : nil }

  /// Smaže dávku z fronty; odesílanou nejde. Rozpracované části na Macu po týdnu zmizí samy.
  func removeQueued(_ id: UUID) {
    queue.removeAll { $0.id == id && $0.status != .sending }
    saveQueue()
  }

  /// Nový cíl dávky: jiná relace, jiný Mac nebo jen nový pokus. Dávka se zařadí znovu.
  func retarget(_ id: UUID, macID: UUID, target: SessionRef, title: String) {
    guard let i = queue.firstIndex(where: { $0.id == id }), queue[i].status != .sending, queue[i].status != .delivered
    else { return }
    queue[i].macID = macID
    // Klíč nového cíle, jinak by dávka pro jiný Mac zůstala nedoručitelná.
    queue[i].macKeyID = pairedMacs.first { $0.macID == macID }?.keyID
    queue[i].target = target
    queue[i].targetTitle = title
    queue[i].status = .waiting
    queue[i].result = nil
    saveQueue()
    Task { await flushQueue() }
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
    macID: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!, macName: String(localized: "Ukázkový Mac"),
    deviceKey: Data(count: 32))
  static let displays = [
    DisplayInfo(id: 1, name: String(localized: "Vestavěný displej"), width: 3024, height: 1964),
    DisplayInfo(id: 2, name: String(localized: "Externí monitor"), width: 3840, height: 2160),
  ]
  static let folderApp = UUID().uuidString
  static let library = LibrarySnapshot(
    sessions: [
      SessionInfo(
        id: UUID().uuidString, title: String(localized: "Onboarding v2"), folderID: folderApp, updatedAt: Date(),
        isOpenOnMac: true),
      SessionInfo(
        id: UUID().uuidString, title: String(localized: "Košík a platba"), folderID: folderApp,
        updatedAt: Date().addingTimeInterval(-86400)),
    ],
    folders: [
      FolderInfo(id: folderApp, name: String(localized: "Mobilní appka"), kind: .cloud),
      FolderInfo(
        id: UUID().uuidString, name: String(localized: "Chyby"), kind: .team, ownerName: String(localized: "Tým QA")),
      FolderInfo(id: UUID().uuidString, name: String(localized: "Poznámky"), kind: .local),
    ])
}
