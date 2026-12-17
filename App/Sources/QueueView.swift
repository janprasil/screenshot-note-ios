import Photos
import ScreenshotNoteLink
import SwiftUI

struct QueueView: View {
  @EnvironmentObject var model: AppModel
  /// Dávka, pro kterou se vybírá relace na připojeném Macu.
  @State private var picking: Pick?
  /// Dávka možná už je na jiném Macu; před přesměrováním se ptá.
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
        // Mezitím se mohl připojit jiný Mac; relace z jeho knihovny by na původní nedošla.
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
        // Jiná relace nebo jiný Mac: vybírá se na Macu, který je teď připojený.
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

  /// Jiný Mac mohl dávku přijmout bez odpovědi; jen Mac, který odpověděl chybou, ji určitě nemá.
  func maybeElsewhere(than macID: UUID) -> Bool {
    (attemptedOn ?? []).contains { $0 != macID && !(status == .failed && $0 == self.macID) }
  }

  /// Chyby, které spraví nový pokus se stejným cílem.
  var retryable: Bool {
    switch result?.failure {
    case .unknownSession, .noAccess: return false
    default: return true
    }
  }
}
