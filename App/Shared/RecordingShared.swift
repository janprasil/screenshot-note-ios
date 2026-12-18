import ActivityKit
import AppIntents
import Foundation
import ScreenshotNoteLink
import UserNotifications

/// The running recording. Survives the app being killed and a phone restart.
struct RecordingState: Codable, Equatable {
  var startedAt: Date
  var macID: UUID
  /// Picked in the review; only recordings started by an older app have it.
  var target: SessionRef?
  /// Empty without a target.
  var targetTitle: String
  /// Stopped with the button in the Live Activity; review takes shots only up to this time.
  var endedAt: Date?

  /// Key of this recording for the reminder and the Live Activity.
  var key: String { "\(macID.uuidString)-\(Int(startedAt.timeIntervalSince1970))" }
  var reminderID: String { "recording-reminder-\(key)" }
}

/// Recording state in the shared App Group; the Stop action in the Live Activity reads it too.
enum RecordingStore {
  static let appGroup = "group.cz.janprasil.screenshotnote"
  static let file = "recording.json"
  /// Recording in the demo: its own file, so the real recording is not overwritten.
  static let demoFile = "demo-recording.json"
  private static let demoKey = "demo"

  /// The demo is running; shared so that the Stop action in the Live Activity touches the right file.
  static var demoMode: Bool {
    get { UserDefaults(suiteName: appGroup)?.bool(forKey: demoKey) ?? false }
    set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: demoKey) }
  }
  private static var currentFile: String { demoMode ? demoFile : file }

  /// Without the App Group entitlement (unsigned build) the state stays in the app's Application Support.
  static var directory: URL {
    let fm = FileManager.default
    let url =
      fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
      ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  static func load() -> RecordingState? {
    if demoMode {
      guard let data = try? Data(contentsOf: directory.appendingPathComponent(demoFile)) else { return nil }
      return try? JSONDecoder().decode(RecordingState.self, from: data)
    }
    migrateOnce()
    guard
      let data = (try? Data(contentsOf: directory.appendingPathComponent(file))) ?? (try? Data(contentsOf: legacyURL))
    else { return nil }
    return try? JSONDecoder().decode(RecordingState.self, from: data)
  }

  static func save(_ state: RecordingState?) {
    let url = directory.appendingPathComponent(currentFile)
    guard let state else {
      try? FileManager.default.removeItem(at: url)
      // An old file left after a failed move would bring the recording back.
      if !demoMode, legacyURL != url { try? FileManager.default.removeItem(at: legacyURL) }
      return
    }
    try? JSONEncoder().encode(state).write(
      to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  nonisolated(unsafe) private static var migrated = false
  private static var legacyURL: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(file)
  }

  /// Older versions stored the state for the app only; it moves to the App Group once.
  /// Runs on every first read, even when only a notification action launches the app.
  private static func migrateOnce() {
    guard !migrated else { return }
    migrated = true
    let fm = FileManager.default
    let old = legacyURL
    let new = directory.appendingPathComponent(file)
    guard old != new, fm.fileExists(atPath: old.path) else { return }
    if !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new) }
    // The old file goes away only when the new one really exists; otherwise reading continues from the old place.
    if fm.fileExists(atPath: new.path) { try? fm.removeItem(at: old) } else { migrated = false }
  }
}

extension Notification.Name {
  /// The recording state changed outside AppModel, for example with the button in the Live Activity.
  static let recordingStoreChanged = Notification.Name("cz.janprasil.screenshotnote.recordingStoreChanged")
}

/// Live Activity "Recording into session X".
struct RecordingActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var startedAt: Date
    var endedAt: Date?
  }

  /// Recording key; the activity of another recording is ended.
  var key: String
  var targetTitle: String
}

/// Stops the recording from the Live Activity. Sends nothing; picking the items happens in the app.
struct StopRecordingIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "liveActivity.stopRecording"
  static var description = IntentDescription("liveActivity.stopsRecordingSessionChoose")
  static var isDiscoverable = false

  init() {}

  func perform() async throws -> some IntentResult {
    guard var recording = RecordingStore.load(), recording.endedAt == nil else { return .result() }
    recording.endedAt = Date()
    RecordingStore.save(recording)
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [recording.reminderID])
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [recording.reminderID])
    await RecordingActivity.showEnded(recording)
    await MainActor.run { NotificationCenter.default.post(name: .recordingStoreChanged, object: nil) }
    return .result()
  }
}

/// Starting and ending the Live Activity.
enum RecordingActivity {
  static func content(_ recording: RecordingState) -> ActivityContent<RecordingActivityAttributes.ContentState> {
    ActivityContent(state: .init(startedAt: recording.startedAt, endedAt: recording.endedAt), staleDate: nil)
  }

  /// Stopped recording: the activity ends with a prompt to review and stays on the Lock Screen for a while.
  static func showEnded(_ recording: RecordingState) async {
    for activity in Activity<RecordingActivityAttributes>.activities where activity.attributes.key == recording.key {
      await activity.end(content(recording), dismissalPolicy: .default)
    }
  }
}
