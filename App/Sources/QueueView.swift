import Photos
import ScreenshotNoteLink
import SwiftUI

struct QueueView: View {
  @EnvironmentObject var model: AppModel
  /// Batch for which a session is being picked on the connected Mac.
  @State private var picking: Pick?
  /// The batch may already be on another Mac; asks before rerouting.
  @State private var confirming: Pick?

  struct Pick: Hashable, Identifiable {
    let batchID: UUID
    let macID: UUID
    var id: UUID { batchID }
  }

  var body: some View {
    List {
      if let p = model.sendProgress {
        Section("queue.progress.title") {
          ProgressView(value: Double(p.sent), total: Double(max(p.total, 1)))
          Text("queue.keepAppOpenUntil")
            .font(.footnote).foregroundStyle(Color.snMuted)
        }
      }
      ForEach(model.queue.reversed()) { b in
        QueueRow(batch: b) { pick in
          if b.maybeElsewhere(than: pick.macID) { confirming = pick } else { picking = pick }
        }
      }
      if model.queue.isEmpty { Text("queue.queueEmpty").foregroundStyle(Color.snMuted) }
    }
    .navigationDestination(item: $picking) { pick in
      SessionPicker(selected: model.queue.first { $0.id == pick.batchID }?.target) { ref, title in
        // Another Mac may have connected meanwhile; a session from its library would not reach the original one.
        guard model.connectedMac?.macID == pick.macID else { return }
        model.retarget(pick.batchID, macID: pick.macID, target: ref, title: title)
      }
    }
    .confirmationDialog(
      "queue.batchMayAlreadyOriginal",
      isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible,
      presenting: confirming
    ) { pick in
      Button("queue.sendAnyway") {
        picking = pick; confirming = nil
      }
      Button("common.cancel", role: .cancel) { confirming = nil }
    } message: { _ in
      Text(
        "queue.transferOriginalMacEnded"
      )
    }
    .navigationTitle("queue.title")
    .toolbar { Button("queue.clearDelivered") { model.clearDelivered() } }
    .refreshable { await model.flushQueue() }
  }
}

struct QueueRow: View {
  @EnvironmentObject var model: AppModel
  let batch: QueuedBatch
  /// Pick a session for the batch on the connected Mac.
  let reroute: (QueueView.Pick) -> Void

  var body: some View {
    let b = batch
    VStack(alignment: .leading, spacing: 6) {
      Text("queue.item.title \(b.targetTitle) \(b.assetIDs.count)").font(.headline)
      Text(describe(b)).font(.footnote).foregroundStyle(
        b.result?.showsNotices == true || b.status == .failed ? Color.snWarning : Color.snMuted)
      if let mac = model.connectedMac, b.canReroute(to: mac.macID) {
        // Another session or another Mac: picked on the Mac connected now.
        Button(b.macID != mac.macID ? "queue.send \(mac.macName)" : "queue.chooseAnotherSession") {
          reroute(QueueView.Pick(batchID: b.id, macID: mac.macID))
        }
        .buttonStyle(.borderless)
        .font(.footnote.weight(.semibold))
      }
      if b.status == .failed, b.macID == model.connectedMac?.macID, b.retryable {
        Button("common.tryAgain") { model.retarget(b.id, macID: b.macID, target: b.target, title: b.targetTitle) }
          .buttonStyle(.borderless)
          .font(.footnote.weight(.semibold))
      }
    }
    .swipeActions {
      if b.status != .sending {
        Button("queue.delete", role: .destructive) { model.removeQueued(b.id) }
      }
    }
  }

  func describe(_ b: QueuedBatch) -> String {
    switch b.status {
    case .waiting:
      return model.activeMac?.macID == b.macID
        ? String(
          localized: "queue.status.waitingForMac", defaultValue: "Waiting until the Mac is nearby and the app is open.")
        : String(
          localized: "queue.status.waitingForOtherMac", defaultValue: "For another Mac, which isn't connected now.")
    case .sending: return String(localized: "queue.status.sending", defaultValue: "Sending…")
    case .failed:
      return b.result?.failure?.message ?? String(localized: "queue.status.failed", defaultValue: "Couldn't deliver.")
    case .delivered:
      guard let r = b.result else { return String(localized: "queue.status.delivered", defaultValue: "Delivered.") }
      let notices = r.noticeMessages
      if notices.isEmpty {
        return String(localized: "queue.status.deliveredCount", defaultValue: "Delivered \(r.delivered).")
      }
      // Narrow list: "a, b, c" in both languages.
      let list = notices.formatted(.list(type: .and, width: .narrow))
      return String(localized: "queue.status.deliveredWithNotices", defaultValue: "Delivered \(r.delivered), \(list).")
    }
  }
}

extension QueuedBatch {
  /// Failed, or waiting for another Mac than the connected one: the user can send it elsewhere.
  func canReroute(to connectedMacID: UUID) -> Bool {
    status == .failed || (status == .waiting && macID != connectedMacID)
  }

  /// Another Mac may have accepted the batch without answering; only the Mac that answered with a failure surely does
  /// not have it.
  func maybeElsewhere(than macID: UUID) -> Bool {
    (attemptedOn ?? []).contains { $0 != macID && !(status == .failed && $0 == self.macID) }
  }

  /// Failures that a new attempt with the same target fixes.
  var retryable: Bool {
    switch result?.failure {
    case .unknownSession, .noAccess: return false
    default: return true
    }
  }
}
