import Photos
import ScreenshotNoteLink
import SwiftUI

// Recording on the iPhone: start, stop, Live Activity and opening the recording screens.
extension AppModel {
  /// How far back the start of a recording can be moved at most.
  static let maxRewind: TimeInterval = 3600

  /// The session is picked in the review, when the shots are known.
  func startRecording(startedAt: Date = Date()) {
    guard let mac = activeMac ?? (demo ? DemoData.mac : nil) else { return }
    let start = max(startedAt, Date().addingTimeInterval(-Self.maxRewind))
    let state = RecordingState(startedAt: start, macID: mac.macID, target: nil, targetTitle: "")
    recording = state
    // The demo saves to its own file and schedules no reminders; permission is asked only at the first recording.
    RecordingStore.save(recording)
    if !demo { Task { await ReminderCenter.shared.schedule(for: state) { [weak self] in self?.recording == state } } }
    syncLiveActivity()
  }

  func cancelRecording() {
    if let recording, !demo { ReminderCenter.shared.cancel(for: recording) }
    recording = nil
    recordingRoute = nil
    // In the demo only its file is deleted; the real recording stays.
    RecordingStore.save(nil)
    syncLiveActivity()
  }

  /// The review stops the recording, like Stop in the Live Activity; Continue recording resumes it.
  func stopRecording() {
    guard var state = recording, state.endedAt == nil else { return }
    state.endedAt = Date()
    recording = state
    RecordingStore.save(state)
    if !demo { ReminderCenter.shared.cancel(for: state) }
    syncLiveActivity()
  }

  /// A recording stopped in the Live Activity continues from where it stopped.
  func resumeRecording() {
    guard var state = recording, state.endedAt != nil else { return }
    state.endedAt = nil
    recording = state
    RecordingStore.save(state)
    if !demo { Task { await ReminderCenter.shared.schedule(for: state) { [weak self] in self?.recording == state } } }
    syncLiveActivity()
  }

  /// State from the shared file; an action in the Live Activity may have changed it.
  func reloadRecording() {
    let stored = Self.storedRecording()
    if stored != recording { recording = stored }
  }

  /// Live Activity from the recording state; none in the demo.
  func syncLiveActivity() {
    let previous = liveActivitySync
    liveActivitySync = Task { [weak self] in
      await previous?.value
      // The state is read when the task runs, not when it is called.
      guard let self else { return }
      await LiveActivityController.sync(self.recording)
    }
  }

  /// A reminder or the Live Activity opens the recording; for a stopped one or Finish, the review directly.
  func openRecording(review: Bool) {
    guard recording != nil else { return }
    // A review in progress or an open recording stays as it is.
    if reviewVisible || (!review && recordingScreens > 0) { return }
    popToRoot()
    // The new navigation exists only after rootID changes.
    Task { @MainActor in self.recordingRoute = review ? .review : .recording }
  }

  func capturesSinceStart() -> [PHAsset] {
    guard let recording else { return [] }
    return CaptureLibrary.captures(from: recording.startedAt, to: recording.endedAt ?? Date())
  }

  /// The session open on the Mac, fresh from it; nil without a connection.
  func openSessionOnMac() async -> SessionInfo? {
    guard !demo, connection == .connected else { return nil }
    await refreshLibraryOnly()
    return library.sessions.first(where: \.isOpenOnMac)
  }

  /// Stops the recording and queues the selected items.
  func finishRecording(sending assets: [PHAsset], target: SessionRef, title: String) {
    guard let recording else { return }
    enqueue(assets.map(\.localIdentifier), macID: recording.macID, target: target, title: title)
    cancelRecording()
  }

  /// Stops the recording; the selected items wait on the home screen until a session is picked.
  func saveRecordingForLater(_ assets: [PHAsset]) {
    guard let recording else { return }
    // The demo keeps nothing, like it queues nothing.
    if !assets.isEmpty && !demo {
      savedRecordings.append(
        SavedRecording(
          id: UUID(), macID: recording.macID, assetIDs: assets.map(\.localIdentifier), createdAt: recording.startedAt))
      saveSavedRecordings()
    }
    cancelRecording()
  }

  /// A saved recording goes to the connected Mac, whose library the session came from.
  func sendSaved(_ saved: SavedRecording, assets: [PHAsset], target: SessionRef, title: String) {
    enqueue(
      assets.map(\.localIdentifier), macID: connectedMac?.macID ?? saved.macID, target: target, title: title)
    removeSaved(saved.id)
  }

  func removeSaved(_ id: UUID) {
    savedRecordings.removeAll { $0.id == id }
    saveSavedRecordings()
  }

  /// Drops shots deleted from Photos, and recordings with none left.
  func pruneSavedRecordings() {
    // Without full access a deleted item cannot be told from a hidden one.
    guard CaptureLibrary.access == .full, !savedRecordings.isEmpty else { return }
    let pruned = savedRecordings.compactMap { $0.remaining(in: Set(CaptureLibrary.assets(withIDs: $0.assetIDs).keys)) }
    guard pruned != savedRecordings else { return }
    savedRecordings = pruned
    saveSavedRecordings()
  }

  private func saveSavedRecordings() { FileStore.save(savedRecordings, as: "saved-recordings.json") }

  private func enqueue(_ assetIDs: [String], macID: UUID, target: SessionRef, title: String) {
    // The demo queues nothing; the batch would be sent after a restart.
    guard !assetIDs.isEmpty, !demo else { return }
    queue.append(
      QueuedBatch(
        id: UUID(), macID: macID, target: target, targetTitle: title, assetIDs: assetIDs, createdAt: Date(),
        macKeyID: keyID(for: macID)))
    saveQueue()
    Task { await flushQueue() }
  }
}

/// The session a review sends to.
enum ReviewTarget {
  /// The session open on the Mac first, as for shots of the Mac; then the recording's own target; else a new session.
  static func initial(open: SessionInfo?, previous: SessionRef?, previousTitle: String) -> (SessionRef, String) {
    if let open { return (.existing(id: open.id), open.title) }
    if let previous { return (previous, previousTitle) }
    return (.newSession(), String(localized: "common.newSession", defaultValue: "New session"))
  }

  /// The session open on the Mac when the batch goes elsewhere; the Mac would park the batch in Unsaved sessions.
  static func conflict(open: SessionInfo?, target: SessionRef) -> SessionInfo? {
    guard let open, !sameSession(open.id, target.id) else { return nil }
    return open
  }
}
