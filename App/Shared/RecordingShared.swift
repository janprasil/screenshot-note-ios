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
  /// Nahrávání v ukázce: vlastní soubor, skutečné nahrávání se nepřepíše.
  static let demoFile = "demo-recording.json"
  private static let demoKey = "demo"

  /// Ukázka běží; sdílené, aby akce Ukončit z Live Activity sáhla na správný soubor.
  static var demoMode: Bool {
    get { UserDefaults(suiteName: appGroup)?.bool(forKey: demoKey) ?? false }
    set { UserDefaults(suiteName: appGroup)?.set(newValue, forKey: demoKey) }
  }
  private static var currentFile: String { demoMode ? demoFile : file }

  /// Bez nároku na App Group (nepodepsaný build) zůstává stav v Application Support appky.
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
      // Starý soubor po nepovedeném přesunu by nahrávání vrátil.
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

  /// Starší verze ukládala stav jen pro appku; jednou se přesune do App Group.
  /// Běží při každém prvním čtení, i když appku spustí jen akce z oznámení.
  private static func migrateOnce() {
    guard !migrated else { return }
    migrated = true
    let fm = FileManager.default
    let old = legacyURL
    let new = directory.appendingPathComponent(file)
    guard old != new, fm.fileExists(atPath: old.path) else { return }
    if !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new) }
    // Starý soubor zmizí, jen když nový opravdu existuje; jinak se čte dál ze starého místa.
    if fm.fileExists(atPath: new.path) { try? fm.removeItem(at: old) } else { migrated = false }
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
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [recording.reminderID])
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
