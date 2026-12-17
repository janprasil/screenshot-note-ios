import Photos
import ScreenshotNoteLink
import SwiftUI

// Recording on the iPhone: start, stop, Live Activity and opening the recording screens.
extension AppModel {
  /// Nejvýš o kolik jde začátek nahrávání posunout zpět.
  static let maxRewind: TimeInterval = 3600

  func startRecording(target: SessionRef, title: String, startedAt: Date = Date()) {
    guard let mac = activeMac ?? (demo ? DemoData.mac : nil) else { return }
    let start = max(startedAt, Date().addingTimeInterval(-Self.maxRewind))
    let state = RecordingState(startedAt: start, macID: mac.macID, target: target, targetTitle: title)
    recording = state
    // Ukázka ukládá do vlastního souboru a připomínky neplánuje; o oprávnění se žádá až u prvního nahrávání.
    RecordingStore.save(recording)
    if !demo { Task { await ReminderCenter.shared.schedule(for: state) { [weak self] in self?.recording == state } } }
    syncLiveActivity()
  }

  func cancelRecording() {
    if let recording, !demo { ReminderCenter.shared.cancel(for: recording) }
    recording = nil
    recordingRoute = nil
    // V ukázce se maže jen její soubor, skutečné nahrávání zůstane.
    RecordingStore.save(nil)
    syncLiveActivity()
  }

  /// Nahrávání ukončené v Live Activity běží dál od místa, kde přestalo.
  func resumeRecording() {
    guard var state = recording, state.endedAt != nil else { return }
    state.endedAt = nil
    recording = state
    RecordingStore.save(state)
    if !demo { Task { await ReminderCenter.shared.schedule(for: state) { [weak self] in self?.recording == state } } }
    syncLiveActivity()
  }

  /// Stav ze sdíleného souboru; mohla ho změnit akce z Live Activity.
  func reloadRecording() {
    let stored = Self.storedRecording()
    if stored != recording { recording = stored }
  }

  /// Live Activity podle stavu nahrávání; v ukázce žádná.
  func syncLiveActivity() {
    let previous = liveActivitySync
    liveActivitySync = Task { [weak self] in
      await previous?.value
      // Stav se čte až při běhu, ne při volání.
      guard let self else { return }
      await LiveActivityController.sync(self.recording)
    }
  }

  /// Připomínka nebo Live Activity otevře nahrávání, u ukončeného nebo Dokončit rovnou kontrolu.
  func openRecording(review: Bool) {
    guard recording != nil else { return }
    // Rozdělaná kontrola nebo otevřené nahrávání zůstávají, jak jsou.
    if reviewVisible || (!review && recordingScreens > 0) { return }
    popToRoot()
    // Nová navigace vznikne až po změně rootID.
    Task { @MainActor in self.recordingRoute = review ? .review : .recording }
  }

  func capturesSinceStart() -> [PHAsset] {
    guard let recording else { return [] }
    return CaptureLibrary.captures(from: recording.startedAt, to: recording.endedAt ?? Date())
  }

  /// Ukončí nahrávání a zařadí vybrané položky do fronty.
  func finishRecording(sending assets: [PHAsset]) {
    guard let recording else { return }
    // Ukázka nic nezařazuje; dávka by se po restartu poslala.
    if !assets.isEmpty && !demo {
      queue.append(
        QueuedBatch(
          id: UUID(), macID: recording.macID, target: recording.target, targetTitle: recording.targetTitle,
          assetIDs: assets.map(\.localIdentifier), createdAt: Date(),
          macKeyID: keyID(for: recording.macID)))
      saveQueue()
    }
    cancelRecording()
    Task { await flushQueue() }
  }
}
