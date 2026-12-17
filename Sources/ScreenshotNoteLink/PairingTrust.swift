import Foundation

/// Where the invite came from. A link from another app or the web is always confirmed before pairing.
public enum PairingSource: Sendable, Equatable {
  /// The built-in QR scanner in the app.
  case scanner
  /// An opened link (universal link) or pasted text.
  case link
}

/// What pairing does to the list of paired Macs.
public enum PairingOutcome: Equatable, Sendable {
  /// A new Mac; it becomes active only when none is active.
  case add(activate: Bool)
  /// A Mac with the same `macID` is already paired with another key; only explicit consent may replace it.
  case replace(PairedMac, activate: Bool)
}

extension PairedMac {
  /// Key fingerprint: a queued batch belongs only to the Mac with this key.
  public var keyID: String { LinkCrypto.sha256(deviceKey).prefix(16).map { String(format: "%02x", $0) }.joined() }
}

/// Trust rules for pairing and delivery; the app only shows them.
public enum PairingTrust {
  /// An invite from a link needs consent before connecting to the Mac.
  public static func needsConsent(_ source: PairingSource) -> Bool { source == .link }

  /// An already paired Mac with the same `macID` as the invite.
  public static func existing(for invite: PairingInvite, in paired: [PairedMac]) -> PairedMac? {
    paired.first { $0.macID == invite.macID }
  }

  /// Result of saving a newly paired Mac.
  public static func outcome(for mac: PairedMac, paired: [PairedMac], active: UUID?) -> PairingOutcome {
    let hasActive = active.map { id in paired.contains { $0.macID == id } } ?? false
    if let old = paired.first(where: { $0.macID == mac.macID }) {
      // A replaced Mac stays active only if it was active.
      return .replace(old, activate: active == old.macID || !hasActive)
    }
    return .add(activate: !hasActive)
  }

  /// Saves the Mac according to the result. Replacing without `allowReplace` does not change the list.
  public static func apply(_ mac: PairedMac, to paired: [PairedMac], active: UUID?, allowReplace: Bool) -> (
    paired: [PairedMac], active: UUID?, saved: Bool
  ) {
    switch outcome(for: mac, paired: paired, active: active) {
    case .add(let activate):
      return (paired + [mac], activate ? mac.macID : active, true)
    case .replace(_, let activate):
      guard allowReplace else { return (paired, active, false) }
      return (paired.map { $0.macID == mac.macID ? mac : $0 }, activate ? mac.macID : active, true)
    }
  }

  /// Only the Mac with the key a batch was made for may get it. A batch without a fingerprint (older queue) belongs
  /// only to the same `macID`.
  public static func deliverable(batchMacID: UUID, batchKeyID: String?, to mac: PairedMac) -> Bool {
    guard batchMacID == mac.macID else { return false }
    // A batch without a key fingerprint belongs to no verified Mac; it stays in the queue to be removed.
    guard let batchKeyID else { return false }
    return batchKeyID == mac.keyID
  }

  /// One pairing tries at most this many services with a matching `macID` (each may wait up to `openTimeout`).
  public static let maxPairingCandidates = 6

  /// All services found with a matching `macID`; connecting tries them in turn. The version from Bonjour TXT is not
  /// verified,
  /// so it only orders them: services with a supported version first, the others after. The Mac's answer after TLS
  /// decides about another version.
  public static func candidates(for macID: UUID, in discovered: [DiscoveredMac]) -> [DiscoveredMac] {
    let same = discovered.filter { $0.macID == macID }
    return same.filter { $0.outdated == nil } + same.filter { $0.outdated != nil }
  }
}
