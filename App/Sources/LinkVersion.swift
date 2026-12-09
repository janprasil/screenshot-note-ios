import Foundation
import ScreenshotNoteLink

extension LinkOutdated {
  /// Hláška pro iPhone: kterou appku aktualizovat.
  var message: String {
    switch self {
    case .macApp: return String(localized: "Aktualizuj Screenshot Note na Macu. Je starší než appka na iPhonu.")
    case .phoneApp: return String(localized: "Aktualizuj Screenshot Note na iPhonu. Appka na Macu je novější.")
    case .unknown: return String(localized: "Verze appek se neshodují. Aktualizuj Screenshot Note na Macu i na iPhonu.")
    }
  }

  /// Pozvánka z Macu s jinou verzí protokolu; nil, když verze sedí nebo odkaz není pozvánka.
  static func of(inviteURL url: URL) -> LinkOutdated? {
    PairingInvite.protocolVersion(of: url).flatMap { between(phone: linkProtocolVersion, mac: $0) }
  }
}
