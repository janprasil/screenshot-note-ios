import Foundation
import ScreenshotNoteLink
import Security

/// Paired Macs including keys in the Keychain, on this device only.
enum PairedMacStore {
  private static let service = "cz.janprasil.screenshotnote.ios.paired-macs"

  static func load() -> [PairedMac] {
    var query = base()
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else {
      return []
    }
    return (try? JSONDecoder().decode([PairedMac].self, from: data)) ?? []
  }

  static func save(_ macs: [PairedMac]) {
    let data = (try? JSONEncoder().encode(macs)) ?? Data()
    SecItemDelete(base() as CFDictionary)
    var add = base()
    add[kSecValueData as String] = data
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(add as CFDictionary, nil)
  }

  private static func base() -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: "all",
    ]
  }
}

/// A batch waiting for its Mac. Holds only Photos IDs, not copies of the files.
struct QueuedBatch: Codable, Identifiable, Equatable {
  enum Status: String, Codable { case waiting, sending, delivered, failed }

  var id: UUID
  var macID: UUID
  var target: SessionRef
  var targetTitle: String
  var assetIDs: [String]
  var createdAt: Date
  var status: Status = .waiting
  var result: BatchResult?
  /// Macs the batch already started sending to; one of them may have accepted it without answering.
  var attemptedOn: [UUID]?
  /// Key fingerprint of the Mac the batch was made for; another key with the same `macID` does not get it.
  var macKeyID: String?
}

/// Shots of a recording kept for later; the session is picked when they are sent. Holds only Photos IDs.
struct SavedRecording: Codable, Identifiable, Equatable, Hashable {
  var id: UUID
  var macID: UUID
  var assetIDs: [String]
  var createdAt: Date

  /// Without the shots deleted from Photos; nil when none are left.
  func remaining(in existing: Set<String>) -> SavedRecording? {
    var kept = self
    kept.assetIDs = assetIDs.filter(existing.contains)
    return kept.assetIDs.isEmpty ? nil : kept
  }
}

/// Small JSON files in Application Support.
/// Remote series in progress; survives the app ending.
struct RemoteSeriesState: Codable {
  var seriesID: UUID
  /// The series belongs to the Mac it was started on.
  var macID: UUID
  var target: SessionRef
  var title: String
  var shots: Int
  var thumbs: [Data]
  var updatedAt: Date
  /// The Mac saves a series without shots by itself after `LinkTiming.remoteSeriesLifetime`; restoring older state
  /// makes no sense.
  static let lifetime = LinkTiming.phoneSeriesLifetime
  static let file = "remote-series.json"

  static func load(macID: UUID?, now: Date = Date()) -> RemoteSeriesState? {
    guard let s = FileStore.load(file, as: RemoteSeriesState.self), s.macID == macID,
      now.timeIntervalSince(s.updatedAt) < lifetime
    else { return nil }
    return s
  }
}

enum FileStore {
  static var directory: URL {
    let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  static func load<T: Decodable>(_ name: String, as type: T.Type) -> T? {
    guard let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
    return try? JSONDecoder().decode(type, from: data)
  }

  /// The queue and series state belong to this iPhone only: not backed up. Mac screen previews are readable only when
  /// unlocked.
  static func save<T: Encodable>(
    _ value: T?, as name: String, protection: Data.WritingOptions = .completeFileProtectionUntilFirstUserAuthentication
  ) {
    var url = directory.appendingPathComponent(name)
    guard let value else { try? FileManager.default.removeItem(at: url); return }
    guard (try? JSONEncoder().encode(value).write(to: url, options: [.atomic, protection])) != nil else { return }
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }
}
