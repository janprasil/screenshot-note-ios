import Photos
import ScreenshotNoteLink
import SwiftUI

// Recording on the iPhone: start, stop, Live Activity and opening the recording screens.
extension AppModel {
  /// How far back the start of a recording can be moved at most.
  static let maxRewind: TimeInterval = 3600

  func startRecording(target: SessionRef, title: String, startedAt: Date = Date()) {
    guard let mac = activeMac ?? (demo ? DemoData.mac : nil) else { return }
    let start = max(startedAt, Date().addingTimeInterval(-Self.maxRewind))
    let state = RecordingState(startedAt: start, macID: mac.macID, target: target, targetTitle: title)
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

  /// Before sending: the session open on the Mac when the recording goes elsewhere. The Mac would park such a batch
  /// in Unsaved sessions, so the user finishes the open one first or adds the recording to it.
  func openSessionElsewhere() async -> SessionInfo? {
    guard !demo, connection == .connected else { return nil }
    await refreshLibraryOnly()
    return recording?.otherOpenSession(in: library)
  }

  /// The recording goes into the session open on the Mac.
  func retargetRecording(to session: SessionInfo) {
    guard var state = recording else { return }
    state.target = .existing(id: session.id)
    state.targetTitle = session.title
    recording = state
    RecordingStore.save(state)
  }

  /// Stops the recording and queues the selected items.
  func finishRecording(sending assets: [PHAsset]) {
    guard let recording else { return }
    // The demo queues nothing; the batch would be sent after a restart.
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

extension RecordingState {
  /// The session open on the Mac, when this recording targets another one; nil when nothing is open or it is the target.
  func otherOpenSession(in library: LibrarySnapshot) -> SessionInfo? {
    guard let open = library.sessions.first(where: \.isOpenOnMac), !sameSession(open.id, target.id) else { return nil }
    return open
  }
}
