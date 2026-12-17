import Foundation

/// What to do with the Live Activity so it matches the recording. Without ActivityKit, for tests.
public enum LiveActivityPlan {
  public enum Phase: Equatable, Sendable {
    /// Running or stale, can be updated.
    case live
    /// Ended (by the button or by the iOS limit), may still be visible.
    case ended
  }

  public struct Existing: Equatable, Sendable {
    public var id: String
    public var key: String
    public var phase: Phase
    public init(id: String, key: String, phase: Phase) { self.id = id; self.key = key; self.phase = phase }
  }

  public enum Step: Equatable, Sendable {
    /// End and hide right away.
    case remove(id: String)
    /// End with a prompt to review; stays on the Lock Screen for a while.
    case showEnded(id: String)
    /// Update the content of the running activity.
    case update(id: String)
    /// Start a new one (foreground only).
    case request
  }

  /// `recordingKey` nil = nothing is recording. A disabled toggle hides everything.
  public static func steps(recordingKey: String?, ended: Bool, enabled: Bool, existing: [Existing]) -> [Step] {
    guard let key = recordingKey, enabled else { return existing.map { .remove(id: $0.id) } }
    var steps: [Step] = existing.filter { $0.key != key }.map { .remove(id: $0.id) }
    let mine = existing.filter { $0.key == key }
    let live = mine.filter { $0.phase == .live }
    if ended {
      // Stopped recording: a running activity moves to the ended state, an ended one stays.
      return steps + live.map { .showEnded(id: $0.id) }
    }
    if let current = live.first {
      // Continue after Stop or just new content; duplicate activities go away.
      return steps + [.update(id: current.id)] + live.dropFirst().map { .remove(id: $0.id) }
    }
    // An activity ended by the iOS limit (8 h) or by the button is replaced with a new one.
    steps += mine.map { .remove(id: $0.id) }
    return steps + [.request]
  }
}
