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
        Section("Odesílám") {
          ProgressView(value: Double(p.sent), total: Double(max(p.total, 1)))
          Text("Nech appku otevřenou, dokud přenos neskončí. Když ji zavřeš, naváže se tam, kde přestal.")
            .font(.footnote).foregroundStyle(Color.snMuted)
        }
      }
      ForEach(model.queue.reversed()) { b in
        QueueRow(batch: b) { pick in
          if b.maybeElsewhere(than: pick.macID) { confirming = pick } else { picking = pick }
        }
      }
      if model.queue.isEmpty { Text("Fronta je prázdná.").foregroundStyle(Color.snMuted) }
    }
    .navigationDestination(item: $picking) { pick in
      SessionPicker(selected: model.queue.first { $0.id == pick.batchID }?.target) { ref, title in
        // Mezitím se mohl připojit jiný Mac; relace z jeho knihovny by na původní nedošla.
        guard model.connectedMac?.macID == pick.macID else { return }
        model.retarget(pick.batchID, macID: pick.macID, target: ref, title: title)
      }
    }
    .confirmationDialog(
      "Dávka možná už je na původním Macu",
      isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible,
      presenting: confirming
    ) { pick in
      Button("Přesto poslat sem") {
        picking = pick; confirming = nil
      }
      Button("Zrušit", role: .cancel) { confirming = nil }
    } message: { _ in
      Text(
        "Přenos na původní Mac skončil bez odpovědi. Pokud ji Mac přijal, čeká tam na kontrolu a tady by vznikla druhá kopie."
      )
    }
    .navigationTitle("Odesílání")
    .toolbar { Button("Vyčistit hotové") { model.clearDelivered() } }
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
      Text(verbatim: b.targetTitle + " · " + String(localized: "\(b.assetIDs.count) položek")).font(.headline)
      Text(describe(b)).font(.footnote).foregroundStyle(
        b.result?.showsNotices == true || b.status == .failed ? Color.snWarning : Color.snMuted)
      if let mac = model.connectedMac, b.canReroute(to: mac.macID) {
        // Jiná relace nebo jiný Mac: vybírá se na Macu, který je teď připojený.
        Button(b.macID != mac.macID ? "Poslat do Macu \(mac.macName)" : "Vybrat jinou relaci") {
          reroute(QueueView.Pick(batchID: b.id, macID: mac.macID))
        }
        .buttonStyle(.borderless)
        .font(.footnote.weight(.semibold))
      }
      if b.status == .failed, b.macID == model.connectedMac?.macID, b.retryable {
        Button("Zkusit znovu") { model.retarget(b.id, macID: b.macID, target: b.target, title: b.targetTitle) }
          .buttonStyle(.borderless)
          .font(.footnote.weight(.semibold))
      }
    }
    .swipeActions {
      if b.status != .sending {
        Button("Smazat", role: .destructive) { model.removeQueued(b.id) }
      }
    }
  }

  func describe(_ b: QueuedBatch) -> String {
    switch b.status {
    case .waiting:
      return model.activeMac?.macID == b.macID
        ? String(localized: "Čeká, až bude Mac nablízku a appka otevřená.")
        : String(localized: "Pro jiný Mac, ten teď není připojený.")
    case .sending: return String(localized: "Odesílá se…")
    case .failed:
      return b.result?.failure?.message ?? String(localized: "Nepodařilo se doručit.")
    case .delivered:
      guard let r = b.result else { return String(localized: "Doručeno.") }
      let parts = [String(localized: "Doručeno \(r.delivered)")] + r.noticeMessages
      return parts.joined(separator: ", ") + "."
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
