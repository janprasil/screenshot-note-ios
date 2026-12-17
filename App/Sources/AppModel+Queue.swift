import ScreenshotNoteLink
import SwiftUI

// Queue of batches waiting for their Mac, and sending them.
extension AppModel {
  /// Posílá čekající dávky po jedné, jen na Mac, pro který vznikly.
  func flushQueue() async {
    guard !demo else { return }
    // Běžící odesílání si nový požadavek vyřídí po skončení.
    guard !flushing else { flushAgain = true; return }
    flushing = true
    defer {
      flushing = false
      sendProgress = nil
      if flushAgain { flushAgain = false; Task { await flushQueue() } }
    }
    var skipped: Set<UUID> = []
    while let (session, macID, batch) = nextDeliverable(skipping: skipped) {
      let gen = generation
      markAttempted(batch.id, on: macID)
      setStatus(batch.id, .sending)
      do {
        record(try await send(batch, over: session), for: batch.id)
      } catch is ExportError {
        // Export jedné dávky selhal; ostatní pokračují, tahle se zkusí příště.
        setStatus(batch.id, .waiting)
        skipped.insert(batch.id)
        continue
      } catch {
        setStatus(batch.id, .waiting)
        return
      }
      guard gen == generation else { return }
    }
  }

  /// The next waiting batch for the connected Mac.
  private func nextDeliverable(skipping skipped: Set<UUID>) -> (PhoneSession, UUID, QueuedBatch)? {
    // Dávka odejde jen Macu s klíčem, pro který vznikla (ne jinému Macu se stejným ID).
    guard let session, let macID = session.macID, let mac = pairedMacs.first(where: { $0.macID == macID }),
      let batch = queue.first(where: {
        $0.status == .waiting && PairingTrust.deliverable(batchMacID: $0.macID, batchKeyID: $0.macKeyID, to: mac)
          && !skipped.contains($0.id)
      })
    else { return nil }
    return (session, macID, batch)
  }

  private func markAttempted(_ id: UUID, on macID: UUID) {
    if let i = queue.firstIndex(where: { $0.id == id }), queue[i].attemptedOn?.contains(macID) != true {
      queue[i].attemptedOn = (queue[i].attemptedOn ?? []) + [macID]
    }
  }

  private func record(_ result: BatchResult, for id: UUID) {
    guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
    queue[i].result = result
    // Neznámá relace: uživatel vybere jinou, dávka zůstane.
    queue[i].status = result.failure == nil ? .delivered : .failed
    saveQueue()
  }

  private func setStatus(_ id: UUID, _ status: QueuedBatch.Status) {
    guard let i = queue.firstIndex(where: { $0.id == id }) else { return }
    queue[i].status = status
    saveQueue()
  }

  private func send(_ batch: QueuedBatch, over session: PhoneSession) async throws -> BatchResult {
    let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(batch.id.uuidString)
    try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmp) }
    let found = CaptureLibrary.assets(withIDs: batch.assetIDs)
    var files: [String: URL] = [:]
    var items: [ItemHeader] = []
    var missing: [String] = []
    // Bez plného přístupu nejde poznat smazanou položku od skryté; dávka počká.
    guard CaptureLibrary.access == .full else { throw ExportError.noFullAccess }
    for id in batch.assetIDs {
      // Chybí jen to, co ve Fotkách už není. Chyba exportu (iCloud, místo) nechá dávku ve frontě.
      guard let asset = found[id], CaptureLibrary.kind(of: asset) != nil else {
        missing.append(id)
        continue
      }
      let exported: (URL, ItemHeader)
      do { exported = try await CaptureLibrary.export(asset, to: tmp) } catch is CaptureLibrary.UnsupportedType {
        // Formát, který Mac nepřijme, se vynechá jako chybějící.
        missing.append(id)
        continue
      } catch { throw ExportError.failed }
      let (url, header) = exported
      files[id] = url
      items.append(header)
    }
    let header = BatchHeader(batchID: batch.id, target: batch.target, items: items, missingItemIDs: missing)
    return try await session.send(
      batch: header,
      read: { item, offset, size in
        guard let file = files[item.id], offset >= 0 else { throw PhoneLinkError.unexpected("bad read") }
        let h = try FileHandle(forReadingFrom: file)
        defer { try? h.close() }
        try h.seek(toOffset: UInt64(offset))
        return try h.read(upToCount: size) ?? Data()
      },
      progress: { sent, total in
        Task { @MainActor in self.sendProgress = (sent, total) }
      })
  }

  enum ExportError: Error { case noFullAccess, failed }

  /// Smaže dávku z fronty; odesílanou nejde. Rozpracované části na Macu po týdnu zmizí samy.
  func removeQueued(_ id: UUID) {
    queue.removeAll { $0.id == id && $0.status != .sending }
    saveQueue()
  }

  /// Nový cíl dávky: jiná relace, jiný Mac nebo jen nový pokus. Dávka se zařadí znovu.
  func retarget(_ id: UUID, macID: UUID, target: SessionRef, title: String) {
    guard let i = queue.firstIndex(where: { $0.id == id }), queue[i].status != .sending, queue[i].status != .delivered
    else { return }
    queue[i].macID = macID
    // Klíč nového cíle, jinak by dávka pro jiný Mac zůstala nedoručitelná.
    queue[i].macKeyID = keyID(for: macID)
    queue[i].target = target
    queue[i].targetTitle = title
    queue[i].status = .waiting
    queue[i].result = nil
    saveQueue()
    Task { await flushQueue() }
  }

  func clearDelivered() {
    queue.removeAll { $0.status == .delivered }
    saveQueue()
  }

  func saveQueue() { FileStore.save(queue, as: "queue.json") }
}
