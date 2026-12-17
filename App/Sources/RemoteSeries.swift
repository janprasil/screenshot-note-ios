import ScreenshotNoteLink
import UIKit

/// The remote series on the phone: its target, shot count and thumbnails, and the rules that change them.
/// Saving to disk stays with the view; the methods say when the series was reset.
struct RemoteSeries {
  /// A thumbnail of a shot, decoded once.
  struct Thumb {
    let data: Data
    let image: UIImage
  }

  /// What the screen shows after the Mac answered a shot.
  enum ShotOutcome: Equatable {
    /// The answer belongs to an older series.
    case ignored
    case failed(CaptureFailure)
    /// `regionIgnored`: a region was asked for, but the Mac took the whole display.
    case added(regionIgnored: Bool)
  }

  var id = UUID()
  var shots = 0
  /// Thumbnails of the last shots, newest last.
  private(set) var thumbs: [Thumb] = []
  var finished = false
  /// Cíl na Macu zmizel; relaci jde změnit i uprostřed série.
  var targetLost = false
  var target: SessionRef?
  var title = ""
  /// Relace převzatá z Macu; po jejím zavření se cíl vrátí na novou relaci.
  private(set) var followedOpenID: String?

  static let maxThumbs = 4

  /// Rozfocená série patří jedné relaci; před změnou ji jde dokončit, nebo zahodit.
  var asksBeforeChange: Bool { shots > 0 && !targetLost }

  /// Relace otevřená na Macu; dokud je otevřená, fotí se do ní a cíl nejde změnit.
  func isLocked(to open: SessionInfo?) -> Bool {
    open.map { $0.id.lowercased() == target?.id.lowercased() } ?? false
  }

  mutating func reset() {
    id = UUID()
    shots = 0
    thumbs = []
  }

  /// A target picked by the user starts a new series.
  mutating func select(_ target: SessionRef, title: String) {
    self.target = target
    self.title = title
    reset()
    finished = false
    targetLost = false
  }

  /// Bez otevřené relace na Macu je výchozí nová relace.
  mutating func useNewSessionIfUnset() {
    if target == nil { useNewSession() }
  }

  /// Otevřená relace na Macu je cíl, dokud je otevřená; rozfocená série si svůj cíl nechá.
  /// Returns true when the series was reset.
  mutating func follow(open: SessionInfo?) -> Bool {
    guard shots == 0 || targetLost else { return false }
    var didReset = false
    if let open {
      if target?.id.lowercased() != open.id.lowercased() || title != open.title {
        target = .existing(id: open.id)
        title = open.title
        if targetLost {
          targetLost = false
          reset()
          didReset = true
        }
      }
      followedOpenID = open.id.lowercased()
    } else if let followed = followedOpenID {
      followedOpenID = nil
      // Relace se na Macu zavřela: výchozí je zase nová relace.
      if target?.id.lowercased() == followed { useNewSession() }
    }
    return didReset
  }

  /// Applies the Mac's answer to a shot taken in series `seriesID`.
  mutating func apply(_ result: CaptureResult, seriesID: UUID, wantedRegion: Bool) -> ShotOutcome {
    // Mezitím jiná relace: odpověď patří staré sérii.
    guard seriesID == id else { return .ignored }
    if let failure = result.failure {
      if failure == .targetUnavailable { targetLost = true }
      return .failed(failure)
    }
    // Pořadí drží Mac; iPhone ho jen ukazuje.
    shots = max(shots + 1, result.indexInSeries)
    if let data = result.thumbnail, let image = LinkThumbnail.image(data).map({ UIImage(cgImage: $0) }) {
      thumbs = Array((thumbs + [Thumb(data: data, image: image)]).suffix(Self.maxThumbs))
    }
    finished = false
    // Starší Mac výřez nezná a vyfotí celý displej.
    return .added(regionIgnored: wantedRegion && result.region == nil)
  }

  /// Finish was accepted for series `seriesID`. Returns false when another series started meanwhile.
  mutating func finish(_ seriesID: UUID) -> Bool {
    // Mezitím vybraná jiná relace už má vlastní sérii.
    guard seriesID == id else { return false }
    reset()
    finished = true
    return true
  }

  /// Série rozpracovaná před ukončením appky pokračuje.
  mutating func restore(_ saved: RemoteSeriesState) {
    id = saved.seriesID
    target = saved.target
    title = saved.title
    shots = saved.shots
    thumbs = saved.thumbs.compactMap { data in
      LinkThumbnail.image(data).map { Thumb(data: data, image: UIImage(cgImage: $0)) }
    }
  }

  func state(macID: UUID, now: Date = Date()) -> RemoteSeriesState? {
    guard let target else { return nil }
    return RemoteSeriesState(
      seriesID: id, macID: macID, target: target, title: title, shots: shots, thumbs: thumbs.map(\.data),
      updatedAt: now)
  }

  private mutating func useNewSession() {
    target = .newSession()
    title = String(localized: "common.newSession", defaultValue: "New session")
  }
}
