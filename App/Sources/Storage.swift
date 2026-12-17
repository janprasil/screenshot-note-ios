import Foundation
import ScreenshotNoteLink
import Security

/// Spárované Macy včetně klíčů v Keychainu, jen na tomto zařízení.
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

/// Dávka čekající na Mac. Drží jen ID z Fotek, ne kopie souborů.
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
  /// Macy, kam se dávka už začala posílat; některý ji mohl přijmout bez odpovědi.
  var attemptedOn: [UUID]?
  /// Otisk klíče Macu, pro který dávka vznikla; jiný klíč se stejným `macID` ji nedostane.
  var macKeyID: String?
}

/// Malé JSON soubory v Application Support.
/// Rozpracovaná série vzdálených snímků; přežije ukončení appky.
struct RemoteSeriesState: Codable {
  var seriesID: UUID
  /// Série patří Macu, na kterém vznikla.
  var macID: UUID
  var target: SessionRef
  var title: String
  var shots: Int
  var thumbs: [Data]
  var updatedAt: Date
  /// Mac sérii bez snímku po `LinkTiming.remoteSeriesLifetime` uloží sám; starší stav nemá smysl obnovovat.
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

  /// Fronta a stav série patří jen tomuto iPhonu: nejdou do zálohy. Náhledy obrazovky Macu se čtou jen odemčené.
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
