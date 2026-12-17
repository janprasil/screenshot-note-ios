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
    // A service announcing another version is tried too: the Bonjour version is not verified, the Mac's answer after
    // TLS decides.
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
    // Meanwhile the Mac changed or the connection was dropped.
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
      // A verified rejection other than removal: retrying will not help.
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
      // A TLS failure does not say who rejected: a Mac that does not know this iPhone, or another service with the
      // same ID. Keeps trying.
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

  /// Back in the app: Bonjour may be stale, browsing and connecting start again.
  func becameActive() async {
    isActive = true
    guard !demo, onboarded else { return }
    resetRetries()
    if session == nil {
      browser?.cancel()
      browser = nil
      // An old result may point to a dead endpoint; connecting waits for a new one.
      discovered = []
      startBrowsing()
      await connectIfPossible()
    } else {
      await refreshLibrary()
    }
  }

  func becameInactive() { isActive = false }

  /// Short interruption: connection attempts run without a limit again.
  func becameActiveQuietly() { isActive = true }

  /// Displays only; the Capture Mac screen refreshes them continuously.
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

  /// A manual attempt also restarts automatic retries.
  func retryConnect() async {
    resetRetries()
    await connectIfPossible()
  }

  /// Next connection attempt with a growing delay; the Mac may be restarting its listener.
  private func scheduleRetry(_ gen: Int) {
    // After the retries run out it keeps trying every 30 s while the app is in the foreground.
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
    // Waits briefly and tries to connect again.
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
    // An answer from a Mac that is no longer active is dropped.
    guard gen == generation else { return }
    library = l ?? library
    displays = d ?? displays
  }

  /// Library only, without display previews; the Capture Mac screen refreshes it continuously.
  func refreshLibraryOnly() async {
    if demo { library = DemoData.library; return }
    guard let session else { return }
    let gen = generation
    guard let l = try? await session.library(), gen == generation else { return }
    if l != library { library = l }
  }

  /// The Mac the phone is connected to now.
  var connectedMac: PairedMac? { connection == .connected ? activeMac : nil }
}
