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
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return [] }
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
    [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "all"]
  }
}

/// Běžící nahrávání. Přežije zabití appky i restart telefonu.
struct RecordingState: Codable, Equatable {
  var startedAt: Date
  var macID: UUID
  var target: SessionRef
  var targetTitle: String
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
}

/// Malé JSON soubory v Application Support.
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

  static func save<T: Encodable>(_ value: T?, as name: String) {
    let url = directory.appendingPathComponent(name)
    guard let value else { try? FileManager.default.removeItem(at: url); return }
    try? JSONEncoder().encode(value).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }
}
