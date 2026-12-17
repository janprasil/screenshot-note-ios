import Foundation
import ScreenshotNoteLink

extension LinkOutdated {
  /// Hláška pro iPhone: kterou appku aktualizovat.
  var message: String {
    switch self {
    case .macApp:
      return String(
        localized: "link.version.updateScreenshotNoteMac",
        defaultValue: "Update Screenshot Note on your Mac. It is older than the iPhone app.")
    case .phoneApp:
      return String(
        localized: "link.version.updateScreenshotNoteIPhone",
        defaultValue: "Update Screenshot Note on your iPhone. The Mac app is newer.")
    case .unknown:
      return String(
        localized: "link.version.appVersionsNotMatch",
        defaultValue: "The app versions don't match. Update Screenshot Note on both your Mac and iPhone.")
    }
  }

  /// Pozvánka z Macu s jinou verzí protokolu; nil, když verze sedí nebo odkaz není pozvánka.
  static func of(inviteURL url: URL) -> LinkOutdated? {
    PairingInvite.protocolVersion(of: url).flatMap { between(phone: linkProtocolVersion, mac: $0) }
  }
}
