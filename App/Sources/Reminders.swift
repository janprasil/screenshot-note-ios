import ScreenshotNoteLink
import UIKit
import UserNotifications

/// Lokální připomínka dlouhého nahrávání s volbou Dokončit nebo Pokračovat.
@MainActor
final class ReminderCenter: NSObject, UNUserNotificationCenterDelegate {
  static let shared = ReminderCenter()

  enum Action: Equatable { case open, finish }

  private static let categoryID = "recording-reminder"
  private static let finishID = "finish"
  private static let continueID = "continue"

  private let center = UNUserNotificationCenter.current()
  /// Akce z oznámení, než se k ní přihlásí model.
  private var pending: Action?
  var onAction: ((Action) -> Void)? {
    didSet { if let pending, let onAction { self.pending = nil; onAction(pending) } }
  }

  /// Volá se při spuštění, aby akce z oznámení došla i do zavřené appky.
  func register() {
    center.delegate = self
    center.setNotificationCategories([
      UNNotificationCategory(
        identifier: Self.categoryID,
        actions: [
          UNNotificationAction(
            identifier: Self.finishID, title: String(localized: "reminders.finish", defaultValue: "Finish"),
            options: [.foreground]),
          UNNotificationAction(
            identifier: Self.continueID, title: String(localized: "common.continue", defaultValue: "Continue"),
            options: []),
        ],
        intentIdentifiers: [])
    ])
  }

  /// O oprávnění žádá jen poprvé, až když nahrávání začne.
  func schedule(for recording: RecordingState, stillCurrent: @escaping @MainActor () -> Bool) async {
    var status = await center.notificationSettings().authorizationStatus
    if status == .notDetermined {
      _ = try? await center.requestAuthorization(options: [.alert, .sound])
      status = await center.notificationSettings().authorizationStatus
    }
    guard status == .authorized || status == .provisional || status == .ephemeral, stillCurrent() else { return }
    await add(for: recording)
    // Nahrávání mezitím skončilo: připomínka už nemá smysl.
    if !stillCurrent() { cancel(for: recording) }
  }

  /// Ruší jen připomínku daného nahrávání; novější nahrávání má vlastní.
  func cancel(for recording: RecordingState) {
    center.removePendingNotificationRequests(withIdentifiers: [recording.reminderID])
    center.removeDeliveredNotifications(withIdentifiers: [recording.reminderID])
  }

  private func add(for recording: RecordingState) async {
    let fire = RecordingReminder.nextFire(startedAt: recording.startedAt)
    let hours = RecordingReminder.hours(startedAt: recording.startedAt, at: fire)
    let content = UNMutableNotificationContent()
    content.title = String(localized: "reminders.recordingH", defaultValue: "Recording for \(hours) h")
    content.body =
      LiveActivityController.showsTitle
      ? String(
        localized: "reminders.sessionFinishKeepGoing",
        defaultValue: "Session \(recording.targetTitle). Finish it or keep going.")
      : String(localized: "reminders.finishKeepGoing", defaultValue: "Finish it or keep going.")
    content.sound = .default
    content.categoryIdentifier = Self.categoryID
    let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, fire.timeIntervalSinceNow), repeats: false)
    try? await center.add(UNNotificationRequest(identifier: recording.reminderID, content: content, trigger: trigger))
  }

  private func handle(_ actionID: String) async {
    // Stav se čte ze souboru; appka mohla být spuštěná jen kvůli této akci.
    guard let recording = RecordingStore.load() else { return }
    // Další připomínka za 2 h po každé reakci; ukončení nahrávání ji zruší. Ukončené nahrávání už nepřipomíná.
    if actionID != UNNotificationDismissActionIdentifier && recording.endedAt == nil {
      await add(for: recording)
      // Nahrávání mezitím skončilo: nová připomínka se hned zruší.
      if RecordingStore.load() != recording { cancel(for: recording); return }
    }
    switch actionID {
    case Self.finishID:
      deliver(.finish)
    case UNNotificationDefaultActionIdentifier:
      deliver(.open)
    default:
      break
    }
  }

  private func deliver(_ action: Action) {
    if let onAction { onAction(action) } else { pending = action }
  }

  nonisolated func userNotificationCenter(
    _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
  ) async {
    let id = response.actionIdentifier
    await handle(id)
  }

  nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
    async -> UNNotificationPresentationOptions
  {
    [.banner, .sound]
  }
}

/// Delegát oznámení musí být nastavený dřív, než appka doběhne spuštění.
final class AppDelegate: NSObject, UIApplicationDelegate {
  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    MainActor.assumeIsolated { ReminderCenter.shared.register() }
    return true
  }
}
