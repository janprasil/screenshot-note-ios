import ActivityKit
import Foundation
import ScreenshotNoteLink

/// Keeps the Live Activity in sync with the recording state.
@MainActor
enum LiveActivityController {
  static let defaultsKey = "liveActivity"

  /// Toggle in Settings, on by default.
  static var enabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }

  static let titleKey = "lockScreenTitle"
  /// Session name on the Lock Screen and in the reminder; hidden by default.
  static var showsTitle: Bool { UserDefaults.standard.bool(forKey: titleKey) }

  /// Only the app in the foreground starts a new activity; iOS ends it after 8 h and the next return to the app
  /// restores it.
  static func sync(_ recording: RecordingState?) async {
    let activities = Activity<RecordingActivityAttributes>.activities
    // A hidden activity no longer shows anything.
    let existing = activities.compactMap { a -> LiveActivityPlan.Existing? in
      switch a.activityState {
      case .active, .stale: return .init(id: a.id, key: a.attributes.key, phase: .live)
      case .ended: return .init(id: a.id, key: a.attributes.key, phase: .ended)
      default: return nil
      }
    }
    let steps = LiveActivityPlan.steps(
      recordingKey: recording?.key, ended: recording?.endedAt != nil, enabled: enabled, existing: existing)
    for step in steps {
      switch step {
      case .remove(let id):
        await activities.first { $0.id == id }?.end(nil, dismissalPolicy: .immediate)
      case .showEnded(let id):
        if let recording {
          await activities.first { $0.id == id }?.end(RecordingActivity.content(recording), dismissalPolicy: .default)
        }
      case .update(let id):
        if let recording { await activities.first { $0.id == id }?.update(RecordingActivity.content(recording)) }
      case .request:
        guard let recording, ActivityAuthorizationInfo().areActivitiesEnabled else { continue }
        _ = try? Activity.request(
          attributes: RecordingActivityAttributes(
            key: recording.key, targetTitle: showsTitle ? recording.targetTitle : ""),
          content: RecordingActivity.content(recording),
          pushType: nil)
      }
    }
  }
}
