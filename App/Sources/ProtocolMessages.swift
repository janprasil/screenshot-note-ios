import Foundation
import ScreenshotNoteLink

// Texts for protocol codes. Switch without `default`: a new case in the protocol is a missing translation.

extension DeliveryNotice {
  /// Addition to "Delivered N"; the batch result carries the number of skipped items.
  func message(skipped: Int) -> String {
    switch self {
    case .sessionWasTrashed:
      return String(
        localized: "link.notice.sessionTrashMacCreated",
        defaultValue: "the session was in the trash, the Mac created a new one")
    case .folderMissing:
      return String(
        localized: "link.notice.folderMissingSessionTop",
        defaultValue: "the folder is missing, the session is at the top level")
    case .subfolderMissing:
      return String(
        localized: "link.notice.subfolderNoLongerExists",
        defaultValue: "the subfolder no longer exists, the items wait in the folder root")
    case .duplicatesSkipped:
      return String(localized: "link.notice.wereAlreadyMac", defaultValue: "\(skipped) were already on the Mac")
    case .itemsMissingOnPhone:
      return String(localized: "link.notice.someItemsNoLonger", defaultValue: "some items are no longer in Photos")
    }
  }
}

extension BatchResult {
  /// Notices without repeats; skipped items by count, not only by notice.
  /// The current Mac sends notices consistent with the counts; removing repeats and matching `skippedDuplicates`
  /// protects against older or other Mac versions where notices and counts disagree.
  var noticeMessages: [String] {
    var shown: [DeliveryNotice] = []
    for notice in notices where !shown.contains(notice) && (notice != .duplicatesSkipped || skippedDuplicates > 0) {
      shown.append(notice)
    }
    if skippedDuplicates > 0, !shown.contains(.duplicatesSkipped) { shown.append(.duplicatesSkipped) }
    return shown.map { $0.message(skipped: skippedDuplicates) }
  }

  /// The queue row uses the warning color only when it really shows the notice text.
  var showsNotices: Bool { !noticeMessages.isEmpty }
}

extension DeliveryFailure {
  var message: String {
    switch self {
    case .unknownSession:
      return String(
        localized: "link.delivery.macNotKnowSession",
        defaultValue: "The Mac doesn't know this session. Choose another one.")
    case .noAccess:
      return String(
        localized: "link.delivery.noLongerAccessSession",
        defaultValue: "You no longer have access to the session. Choose another one.")
    case .diskFull:
      return String(
        localized: "link.delivery.macRunningOutSpace",
        defaultValue: "The Mac is running out of space. Free some up and try again.")
    case .checksumMismatch:
      return String(
        localized: "link.delivery.transferCorruptedTryAgain", defaultValue: "The transfer was corrupted. Try again.")
    case .internalError: return String(localized: "queue.status.failed", defaultValue: "Couldn't deliver.")
    }
  }
}

extension CaptureFailure {
  var message: String {
    switch self {
    case .tooSoon:
      return String(
        localized: "link.capture.macBusyShotsCame",
        defaultValue: "The Mac is busy or the shots came too quickly. Try again.")
    case .macLocked:
      return String(
        localized: "link.capture.macLockedAsleepUnlock",
        defaultValue: "The Mac is locked or asleep. Unlock it and try again.")
    case .noScreenPermission:
      return String(
        localized: "link.capture.macNotScreenRecording",
        defaultValue:
          "The Mac doesn't have Screen Recording permission. Allow it in System Settings › Privacy & Security.")
    case .displayGone:
      return String(
        localized: "link.capture.displayDisconnectedChangedDisplay",
        defaultValue: "The display was disconnected or changed. The display list is refreshed.")
    case .declinedOnMac:
      return String(localized: "link.capture.shotDeclinedMac", defaultValue: "The shot was declined on the Mac.")
    case .targetUnavailable:
      return String(
        localized: "link.capture.sessionNotAvailableMac",
        defaultValue: "The session isn't available on the Mac. Choose another one.")
    case .internalError:
      return String(
        localized: "link.capture.macCouldNotTake", defaultValue: "The Mac couldn't take the shot. Try again.")
    }
  }
}

extension LinkErrorCode {
  /// Pairing error from the Mac.
  var message: String {
    switch self {
    case .inviteExpired:
      return String(
        localized: "link.error.codeExpiredShowNew", defaultValue: "The code expired. Show a new one on your Mac.")
    case .inviteUsed:
      return String(
        localized: "link.error.codeAlreadyUsedShow",
        defaultValue: "The code was already used. Show a new one on your Mac.")
    case .pairingDeclined:
      return String(
        localized: "link.error.pairingDeclinedIfCode",
        defaultValue: "Pairing declined. If the code didn't match, show a new one on the Mac and try again.")
    case .versionMismatch, .notPaired, .badProof, .malformed:
      return String(localized: "link.error.pairingFailed", defaultValue: "Pairing failed.")
    }
  }
}

extension PhoneLinkError {
  /// What the Mac answered: a rejection or a version mismatch. Nil for errors the Mac did not send.
  var macMessage: String? {
    switch self {
    case .rejected(let code): return code.message
    case .outdated(let outdated): return outdated.message
    default: return nil
    }
  }
}
