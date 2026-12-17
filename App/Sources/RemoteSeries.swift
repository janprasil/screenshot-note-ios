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
  /// The target on the Mac disappeared; the session can be changed even in the middle of a series.
  var targetLost = false
  var target: SessionRef?
  var title = ""
  /// Session taken over from the Mac; after it closes the target goes back to a new session.
  private(set) var followedOpenID: String?

  static let maxThumbs = 4

  /// A series in progress belongs to one session; before a change it can be finished or discarded.
  var asksBeforeChange: Bool { shots > 0 && !targetLost }

  /// Session open on the Mac; while it is open, shots go into it and the target cannot change.
  func isLocked(to open: SessionInfo?) -> Bool {
    open.map { sameSession($0.id, target?.id) } ?? false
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

  /// Without a session open on the Mac the default is a new session.
  mutating func useNewSessionIfUnset() {
    if target == nil { useNewSession() }
  }

  /// The session open on the Mac is the target while it is open; a series in progress keeps its target.
  /// Returns true when the series was reset.
  mutating func follow(open: SessionInfo?) -> Bool {
    guard shots == 0 || targetLost else { return false }
    var didReset = false
    if let open {
      if !sameSession(target?.id, open.id) || title != open.title {
        target = .existing(id: open.id)
        title = open.title
        if targetLost {
          targetLost = false
          reset()
          didReset = true
        }
      }
      followedOpenID = open.id
    } else if let followed = followedOpenID {
      followedOpenID = nil
      // The window closed, so the finished series is no longer waiting for review.
      finished = false
      // The session closed on the Mac: the default is a new session again.
      if sameSession(target?.id, followed) { useNewSession() }
    }
    return didReset
  }

  /// Applies the Mac's answer to a shot taken in series `seriesID`.
  mutating func apply(_ result: CaptureResult, seriesID: UUID, wantedRegion: Bool) -> ShotOutcome {
    // Another session meanwhile: the answer belongs to the old series.
    guard seriesID == id else { return .ignored }
    if let failure = result.failure {
      if failure == .targetUnavailable { targetLost = true }
      return .failed(failure)
    }
    // The Mac keeps the order; the iPhone only shows it.
    shots = max(shots + 1, result.indexInSeries)
    if let data = result.thumbnail, let image = LinkThumbnail.image(data).map({ UIImage(cgImage: $0) }) {
      thumbs = Array((thumbs + [Thumb(data: data, image: image)]).suffix(Self.maxThumbs))
    }
    finished = false
    // An older Mac does not know regions and captures the whole display.
    return .added(regionIgnored: wantedRegion && result.region == nil)
  }

  /// Finish was accepted for series `seriesID`. Returns false when another series started meanwhile.
  mutating func finish(_ seriesID: UUID) -> Bool {
    // Another session picked meanwhile already has its own series.
    guard seriesID == id else { return false }
    reset()
    finished = true
    return true
  }

  /// A series in progress before the app ended continues.
  mutating func restore(_ saved: RemoteSeriesState) {
    id = saved.seriesID
    target = saved.target
    // An older app saved new-session IDs in upper case; the Mac lowercases every ID it gets anyway.
    if case .new(let newID, let name, let folder, let subfolder) = saved.target {
      target = .new(id: newID.lowercased(), title: name, folderID: folder, subfolderID: subfolder)
    }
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

/// One session in two IDs. The Mac sends lower case; older versions and the iPhone's own IDs may differ in case only.
func sameSession(_ a: LibraryID?, _ b: LibraryID?) -> Bool {
  guard let a, let b else { return false }
  return a.caseInsensitiveCompare(b) == .orderedSame
}
