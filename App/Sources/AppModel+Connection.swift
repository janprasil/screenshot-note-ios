import ScreenshotNoteLink
import SwiftUI

// Connection to the active Mac: discovery, connect, retries and library refresh.
extension AppModel {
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

  func dropSession() {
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
      connection = .unavailable(String(localized: "common.outRange", defaultValue: "Out of range"))
      return
    }
    connecting = true
    generation += 1
    let gen = generation
    connection = .connecting
    do {
      try await connect(to: mac, candidates: found, gen: gen)
    } catch PhoneLinkError.rejected(.notPaired), PhoneLinkError.rejected(.badProof) {
      guard gen == generation else { return }
      connecting = false
      connection = .unavailable(
        String(localized: "connection.macRemovedIPhone", defaultValue: "The Mac removed this iPhone"))
    } catch {
      guard gen == generation else { return }
      connecting = false
      session?.close()
      session = nil
      guard let failure = Self.connectFailure(error) else { return }
      connection = .unavailable(failure.message)
      if failure.retry { scheduleRetry(gen) }
    }
  }

  private func connect(to mac: PairedMac, candidates: [DiscoveredMac], gen: Int) async throws {
    let s = try await phone.connect(to: mac, candidates: candidates.map(\.endpoint))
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
  }

  /// What the phone shows after a failed connect, and whether it tries again. Nil: cancelled, nothing to show.
  static func connectFailure(_ error: Error) -> (message: String, retry: Bool)? {
    switch error.linkDisposition {
    case .cancelled: return nil
    case .terminal:
      // Jiné ověřené odmítnutí než odebrání: opakování nepomůže.
      switch error as? PhoneLinkError {
      case .rejected(let code)?: return (code.message, false)
      case .outdated(let outdated)?: return (outdated.message, false)
      default:
        return (
          String(
            localized: "connection.screenshotNoteNotRunning", defaultValue: "Screenshot Note isn't running on the Mac"),
          false
        )
      }
    case .unverifiedTLS:
      // Selhání TLS neříká, kdo odmítl: Mac, který iPhone nezná, nebo cizí služba se stejným ID. Zkouší se dál.
      return (
        String(
          localized: "connection.couldNotVerifyMac",
          defaultValue: "Couldn't verify the Mac. If you removed this iPhone on the Mac, pair again."), true
      )
    case .tryNextCandidate:
      return (
        String(
          localized: "connection.screenshotNoteNotRunning", defaultValue: "Screenshot Note isn't running on the Mac"),
        true
      )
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

  func resetRetries() {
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
    connection = .unavailable(
      String(localized: "connection.connectionMacLost", defaultValue: "The connection to the Mac was lost"))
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

  /// Mac, se kterým je telefon teď spojený.
  var connectedMac: PairedMac? { connection == .connected ? activeMac : nil }
}
