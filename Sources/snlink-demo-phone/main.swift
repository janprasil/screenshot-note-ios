import Foundation
import Network
import ScreenshotNoteLink

// iPhone stand-in for development on the Mac: pairs with the demo Mac and sends a batch.
// Usage: snlink-demo-phone <port> [invite-url]

// Line output, also to a file.
setvbuf(stdout, nil, _IOLBF, 0)

let args = CommandLine.arguments
guard args.count >= 2, let portValue = UInt16(args[1]), let port = NWEndpoint.Port(rawValue: portValue) else {
  print("usage: snlink-demo-phone <port> [invite-url]")
  exit(2)
}
let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: port)
let storeURL = URL(fileURLWithPath: ProcessInfo.processInfo.environment["SNLINK_DIR"] ?? NSHomeDirectory())
  .appendingPathComponent(".snlink-demo-phone.json")

struct Store: Codable { var deviceID = UUID(); var mac: PairedMac? }
var store = (try? JSONDecoder().decode(Store.self, from: Data(contentsOf: storeURL))) ?? Store()
func save() { try? JSONEncoder().encode(store).write(to: storeURL) }

func run() async throws {
  let phone = PhoneLink(deviceID: store.deviceID, deviceName: "Test iPhone")
  if args.count >= 3 {
    guard let invite = URL(string: args[2]).flatMap(PairingInvite.init(url:)) else { print("bad invite"); exit(2) }
    store.mac = try await phone.pair(invite: invite, endpoint: endpoint) { code in
      print("code on the iPhone: \(code) (the demo confirms it itself)"); return true
    }
    save()
    print("paired with \(store.mac!.macName)")
  }
  guard let mac = store.mac else { print("pair first"); exit(2) }
  let session = try await phone.connect(to: mac, endpoint: endpoint)
  if ProcessInfo.processInfo.environment["SNLINK_WAIT"] == "1" {
    // For the removal test: waits until the Mac closes the connection.
    print("connected, waiting for removal")
    do {
      for _ in 0..<20 { _ = try await session.displays(); try await Task.sleep(nanoseconds: 500_000_000) }
      print("STILL CONNECTED")
    } catch {
      print("connection ended: \(error)")
    }
    return
  }
  print("connected to \(session.macName)")
  let displays = try await session.displays()
  print("displeje: \(displays.map { "\($0.name) \($0.width)×\($0.height)" })")
  let library = try await session.library()
  print("sessions: \(library.sessions.map(\.title)), folders: \(library.folders.map(\.name))")
  guard let target = library.sessions.first(where: \.isOpenOnMac) ?? library.sessions.first else { return }

  // Two quick shots in a row: the Mac must reject the second.
  let series = UUID()
  if let display = displays.first {
    let a = try await session.capture(
      CaptureRequest(seriesID: series, displayID: display.id, target: .existing(id: target.id)))
    let b = try await session.capture(
      CaptureRequest(seriesID: series, displayID: display.id, target: .existing(id: target.id)))
    print(
      "shot 1: \(a.failure.map(\.rawValue) ?? "ok #\(a.indexInSeries)"), shot 2 right after it: \(b.failure.map(\.rawValue) ?? "ok")"
    )
  }

  // A batch into a new session, then the same batch again: the second must be all duplicates.
  let files = [Data((0..<600_000).map { UInt8($0 % 253) }), Data("second".utf8)]
  let items = files.enumerated().map { i, d in
    ItemHeader(
      id: "demo/\(i)", kind: i == 0 ? .screenRecording : .screenshot, createdAt: Date().addingTimeInterval(Double(i)),
      byteCount: Int64(d.count), sha256: LinkCrypto.sha256(d), fileExtension: i == 0 ? "mov" : "png")
  }
  let newSession = SessionRef.new(
    id: UUID().uuidString, title: "Z iPhonu \(Date().formatted(date: .omitted, time: .shortened))",
    folderID: library.folders.first?.id, subfolderID: nil)
  let read: (ItemHeader, Int64, Int) async throws -> Data = { item, offset, size in
    let d = files[Int(item.id.split(separator: "/")[1])!]
    return d.subdata(in: Int(offset)..<min(Int(offset) + size, d.count))
  }
  let r1 = try await session.send(batch: BatchHeader(batchID: UUID(), target: newSession, items: items), read: read)
  print(
    "batch 1: delivered \(r1.delivered), duplicates \(r1.skippedDuplicates), notices \(r1.notices.map(\.rawValue)), failure \(r1.failure?.rawValue ?? "-")"
  )
  let r2 = try await session.send(
    batch: BatchHeader(batchID: UUID(), target: newSession, items: items, missingItemIDs: ["smazany/0"]), read: read)
  print("batch 2: delivered \(r2.delivered), duplicates \(r2.skippedDuplicates), notices \(r2.notices.map(\.rawValue))")
  let r3 = try await session.send(
    batch: BatchHeader(batchID: UUID(), target: .existing(id: UUID().uuidString), items: items), read: read)
  print("batch 3 to an unknown session: failure \(r3.failure?.rawValue ?? "-")")

  // The same batch a second time gets the stored result, nothing new is written.
  let again = BatchHeader(batchID: UUID(), target: .existing(id: target.id), items: [items[1]])
  let r4 = try await session.send(batch: again, read: read)
  let r5 = try await session.send(batch: again, read: read)
  print(
    "repeated batch: first \(r4.delivered)/\(r4.skippedDuplicates), again \(r5.delivered)/\(r5.skippedDuplicates), same result \(r4 == r5)"
  )

  // The Mac rejects a header with a path in the extension and closes the connection.
  var bad = items[1]
  bad.fileExtension = "../../x"
  do {
    let r = try await session.send(
      batch: BatchHeader(batchID: UUID(), target: .existing(id: target.id), items: [bad]), read: read)
    print("bad extension: ACCEPTED \(r)")
  } catch {
    print("bad extension: rejected (\(error))")
  }
  session.close()
}

Task {
  do { try await run() } catch { print("chyba: \(error)") }
  exit(0)
}
RunLoop.main.run()
