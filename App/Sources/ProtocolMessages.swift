import Foundation
import ScreenshotNoteLink

// Texty pro kódy protokolu. Switch bez `default`: nový case v protokolu je chyba překladu.

extension DeliveryNotice {
  /// Doplněk k „Doručeno N“; počet přeskočených položek nese výsledek dávky.
  func message(skipped: Int) -> String {
    switch self {
    case .sessionWasTrashed: return String(localized: "relace byla v koši, Mac založil novou")
    case .folderMissing: return String(localized: "složka chybí, relace je v kořeni")
    case .subfolderMissing: return String(localized: "podsložka chybí, položky čekají v kořeni složky")
    case .duplicatesSkipped: return String(localized: "\(skipped) už na Macu bylo")
    case .itemsMissingOnPhone: return String(localized: "některé položky už ve Fotkách nejsou")
    }
  }
}

extension BatchResult {
  /// Upozornění bez opakování; přeskočené položky podle počtu, ne jen podle notice.
  /// Současný Mac posílá notices v souladu s počty; odstranění opakování a sladění s `skippedDuplicates`
  /// chrání před staršími nebo jinými verzemi Macu, u kterých notices a počty nesedí.
  var noticeMessages: [String] {
    var shown: [DeliveryNotice] = []
    for notice in notices where !shown.contains(notice) && (notice != .duplicatesSkipped || skippedDuplicates > 0) {
      shown.append(notice)
    }
    if skippedDuplicates > 0, !shown.contains(.duplicatesSkipped) { shown.append(.duplicatesSkipped) }
    return shown.map { $0.message(skipped: skippedDuplicates) }
  }

  /// Řádek fronty má barvu upozornění, jen když text upozornění opravdu ukáže.
  var showsNotices: Bool { !noticeMessages.isEmpty }
}

extension DeliveryFailure {
  var message: String {
    switch self {
    case .unknownSession: return String(localized: "Mac relaci nezná. Vyber jinou.")
    case .noAccess: return String(localized: "K relaci už nemáš přístup. Vyber jinou.")
    case .diskFull: return String(localized: "Na Macu dochází místo. Uvolni ho a zkus to znovu.")
    case .checksumMismatch: return String(localized: "Přenos se poškodil. Zkus to znovu.")
    case .internalError: return String(localized: "Nepodařilo se doručit.")
    }
  }
}

extension CaptureFailure {
  var message: String {
    switch self {
    case .tooSoon: return String(localized: "Mac je zaneprázdněný nebo snímky šly moc rychle po sobě. Zkus to znovu.")
    case .macLocked: return String(localized: "Mac je zamčený nebo spí. Odemkni ho a zkus to znovu.")
    case .noScreenPermission:
      return String(
        localized: "Mac nemá oprávnění k nahrávání obrazovky. Povol ho v Nastavení systému › Soukromí a zabezpečení.")
    case .displayGone: return String(localized: "Displej se odpojil nebo změnil. Seznam displejů je obnovený.")
    case .declinedOnMac: return String(localized: "Snímek byl na Macu odmítnut.")
    case .targetUnavailable: return String(localized: "Relace na Macu není dostupná. Vyber jinou.")
    case .internalError: return String(localized: "Snímek se na Macu nepovedl. Zkus to znovu.")
    }
  }
}

extension LinkErrorCode {
  /// Chyba párování z Macu.
  var message: String {
    switch self {
    case .inviteExpired: return String(localized: "Kód vypršel. Na Macu zobraz nový.")
    case .inviteUsed: return String(localized: "Kód už byl použitý. Na Macu zobraz nový.")
    case .pairingDeclined:
      return String(localized: "Párování odmítnuto. Pokud kód nesouhlasil, na Macu zobraz nový a zkus to znovu.")
    case .versionMismatch, .notPaired, .badProof, .malformed: return String(localized: "Párování se nepovedlo.")
    }
  }
}
