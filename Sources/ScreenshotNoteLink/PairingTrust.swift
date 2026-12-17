import Foundation

/// Odkud pozvánka přišla. Odkaz z jiné appky nebo webu se před párováním vždy potvrzuje.
public enum PairingSource: Sendable, Equatable {
  /// Vestavěný skener QR v appce.
  case scanner
  /// Otevřený odkaz (universal link) nebo vložený text.
  case link
}

/// Co párování udělá se seznamem spárovaných Maců.
public enum PairingOutcome: Equatable, Sendable {
  /// Nový Mac; aktivní se stane jen tehdy, když žádný aktivní není.
  case add(activate: Bool)
  /// Mac se stejným `macID` už je spárovaný s jiným klíčem; nahradit ho smí jen výslovný souhlas.
  case replace(PairedMac, activate: Bool)
}

extension PairedMac {
  /// Otisk klíče: dávka ve frontě patří jen Macu s tímto klíčem.
  public var keyID: String { LinkCrypto.sha256(deviceKey).prefix(16).map { String(format: "%02x", $0) }.joined() }
}

/// Pravidla důvěry pro párování a doručení; appka je jen zobrazuje.
public enum PairingTrust {
  /// Pozvánka z odkazu potřebuje souhlas ještě před připojením k Macu.
  public static func needsConsent(_ source: PairingSource) -> Bool { source == .link }

  /// Už spárovaný Mac se stejným `macID` jako pozvánka.
  public static func existing(for invite: PairingInvite, in paired: [PairedMac]) -> PairedMac? {
    paired.first { $0.macID == invite.macID }
  }

  /// Výsledek uložení nově spárovaného Macu.
  public static func outcome(for mac: PairedMac, paired: [PairedMac], active: UUID?) -> PairingOutcome {
    let hasActive = active.map { id in paired.contains { $0.macID == id } } ?? false
    if let old = paired.first(where: { $0.macID == mac.macID }) {
      // Nahrazený Mac zůstane aktivní, jen když aktivní byl.
      return .replace(old, activate: active == old.macID || !hasActive)
    }
    return .add(activate: !hasActive)
  }

  /// Uloží Mac podle výsledku. Nahrazení bez `allowReplace` seznam nezmění.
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

  /// Dávku smí dostat jen Mac s klíčem, pro který vznikla. Dávka bez otisku (starší fronta) patří jen stejnému `macID`.
  public static func deliverable(batchMacID: UUID, batchKeyID: String?, to mac: PairedMac) -> Bool {
    guard batchMacID == mac.macID else { return false }
    // Dávka bez otisku klíče nepatří žádnému ověřenému Macu; zůstane ve frontě k odebrání.
    guard let batchKeyID else { return false }
    return batchKeyID == mac.keyID
  }

  /// Nejvýš tolik služeb se shodným `macID` zkusí jedno párování (každá může čekat až `openTimeout`).
  public static let maxPairingCandidates = 6

  /// Všechny nalezené služby se shodným `macID`; spojení je zkouší postupně. Verze z Bonjour TXT není ověřená,
  /// proto jen řadí: služby s podporovanou verzí jdou první, ostatní po nich. O jiné verzi rozhodne až odpověď Macu po TLS.
  public static func candidates(for macID: UUID, in discovered: [DiscoveredMac]) -> [DiscoveredMac] {
    let same = discovered.filter { $0.macID == macID }
    return same.filter { $0.outdated == nil } + same.filter { $0.outdated != nil }
  }
}
