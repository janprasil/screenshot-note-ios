import ActivityKit
import AppIntents
import Foundation
import ScreenshotNoteLink
import UserNotifications

/// Běžící nahrávání. Přežije zabití appky i restart telefonu.
struct RecordingState: Codable, Equatable {
  var startedAt: Date
  var macID: UUID
  var target: SessionRef
  var targetTitle: String
  /// Ukončeno tlačítkem v Live Activity; kontrola bere snímky jen do tohoto času.
  var endedAt: Date?

  /// Klíč tohoto nahrávání pro připomínku a Live Activity.
  var key: String { "\(macID.uuidString)-\(Int(startedAt.timeIntervalSince1970))" }
  var reminderID: String { "recording-reminder-\(key)" }
}

/// Stav nahrávání ve sdílené App Group; čte ho i akce Ukončit z Live Activity.
enum RecordingStore {
  static let appGroup = "group.cz.janprasil.screenshotnote"
  static let file = "recording.json"

  /// Bez nároku na App Group (nepodepsaný build) zůstává stav v Application Support appky.
  static var directory: URL {
    let fm = FileManager.default
    let url = fm.containerURL(forSecurityApplicationGroupIdentifier: appGroup) ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? fm.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  static func load() -> RecordingState? {
    guard let data = try? Data(contentsOf: directory.appendingPathComponent(file)) else { return nil }
    return try? JSONDecoder().decode(RecordingState.self, from: data)
  }

  static func save(_ state: RecordingState?) {
    let url = directory.appendingPathComponent(file)
    guard let state else { try? FileManager.default.removeItem(at: url); return }
    try? JSONEncoder().encode(state).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  /// Starší verze ukládala stav jen pro appku; jednou se přesune do App Group.
  static func migrate(from legacyDirectory: URL) {
    let old = legacyDirectory.appendingPathComponent(file), new = directory.appendingPathComponent(file)
    guard old != new, FileManager.default.fileExists(atPath: old.path) else { return }
    if !FileManager.default.fileExists(atPath: new.path) { try? FileManager.default.moveItem(at: old, to: new) }
    try? FileManager.default.removeItem(at: old)
  }
}

extension Notification.Name {
  /// Stav nahrávání se změnil mimo AppModel, třeba tlačítkem v Live Activity.
  static let recordingStoreChanged = Notification.Name("cz.janprasil.screenshotnote.recordingStoreChanged")
}

/// Live Activity „Nahrávám do relace X“.
struct RecordingActivityAttributes: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var startedAt: Date
    var endedAt: Date?
  }

  /// Klíč nahrávání; aktivita jiného nahrávání se ukončí.
  var key: String
  var targetTitle: String
}

/// Ukončí nahrávání z Live Activity. Nic neposílá, výběr položek proběhne v appce.
struct StopRecordingIntent: LiveActivityIntent {
  static var title: LocalizedStringResource = "Ukončit nahrávání"
  static var description = IntentDescription("Ukončí nahrávání do relace. Co poslat do Macu, vybereš v appce.")
  static var isDiscoverable = false

  init() {}

  func perform() async throws -> some IntentResult {
    guard var recording = RecordingStore.load(), recording.endedAt == nil else { return .result() }
    recording.endedAt = Date()
    RecordingStore.save(recording)
    UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [recording.reminderID])
    await RecordingActivity.showEnded(recording)
    await MainActor.run { NotificationCenter.default.post(name: .recordingStoreChanged, object: nil) }
    return .result()
  }
}

/// Spouštění a ukončování Live Activity.
enum RecordingActivity {
  static func content(_ recording: RecordingState) -> ActivityContent<RecordingActivityAttributes.ContentState> {
    ActivityContent(state: .init(startedAt: recording.startedAt, endedAt: recording.endedAt), staleDate: nil)
  }

  /// Ukončené nahrávání: aktivita skončí s výzvou ke kontrole a chvíli zůstane na zamčené obrazovce.
  static func showEnded(_ recording: RecordingState) async {
    for activity in Activity<RecordingActivityAttributes>.activities where activity.attributes.key == recording.key {
      await activity.end(content(recording), dismissalPolicy: .default)
    }
  }
}
