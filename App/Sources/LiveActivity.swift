import ActivityKit
import Foundation
import ScreenshotNoteLink

/// Drží Live Activity ve shodě se stavem nahrávání.
@MainActor
enum LiveActivityController {
  static let defaultsKey = "liveActivity"

  /// Přepínač v Nastavení, výchozí zapnuto.
  static var enabled: Bool { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }

  static let titleKey = "lockScreenTitle"
  /// Název relace na zamčené obrazovce a v připomínce; výchozí skrytý.
  static var showsTitle: Bool { UserDefaults.standard.bool(forKey: titleKey) }

  /// Novou aktivitu spustí jen appka v popředí; iOS ji po 8 h ukončí a další návrat do appky ji obnoví.
  static func sync(_ recording: RecordingState?) async {
    let activities = Activity<RecordingActivityAttributes>.activities
    // Schovaná aktivita už nic neukazuje.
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
