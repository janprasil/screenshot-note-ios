import Foundation

/// Verze protokolu. Zvedá se při nekompatibilní změně zpráv.
/// Stabilní napříč verzemi zůstává `hello`, `error` a parametr `v` v QR kódu i v Bonjour TXT.
public let linkProtocolVersion = 1

/// Kterou appku aktualizovat, když se verze protokolu neshodují.
public enum LinkOutdated: Equatable, Sendable {
  /// Appka na Macu je starší.
  case macApp
  /// Appka na iPhonu je starší.
  case phoneApp
  /// Verzi druhé strany neznáme.
  case unknown

  /// Nil, když verze sedí. Verzi hlásí Mac od protokolu 1; bez ní je u novějšího iPhonu Mac starší.
  public static func between(phone: Int, mac: Int?) -> LinkOutdated? {
    guard let mac else { return phone > 1 ? .macApp : .unknown }
    if mac == phone { return nil }
    return mac < phone ? .macApp : .phoneApp
  }
}

/// Nejmenší odstup mezi vzdálenými snímky. Hlídá ho Mac i iPhone.
public let minimumCaptureInterval: TimeInterval = 0.25

/// ID relace, složky nebo podsložky tak, jak ho vede Mac (UUID, „default“, u místní podsložky relativní cesta).
public typealias LibraryID = String

/// Cíl snímků: existující relace, nebo nová relace s ID vygenerovaným na iPhonu.
public enum SessionRef: Codable, Equatable, Sendable {
  case existing(id: LibraryID)
  case new(id: LibraryID, title: String, folderID: LibraryID?, subfolderID: LibraryID?)

  public var id: LibraryID {
    switch self {
    case .existing(let id), .new(let id, _, _, _): return id
    }
  }

  /// Nová relace má ID z iPhonu, a to vždy UUID; ostatní ID Mac jen vyhledá, nikdy z nich nestaví cestu.
  public var isWellFormed: Bool {
    func ok(_ id: LibraryID?) -> Bool { id.map { !$0.isEmpty && $0.utf8.count <= 512 } ?? true }
    switch self {
    case .existing(let id): return ok(id)
    case .new(let id, let title, let folderID, let subfolderID):
      return UUID(uuidString: id) != nil && title.utf8.count <= 500 && ok(folderID) && ok(subfolderID)
    }
  }
}

public struct Hello: Codable, Equatable, Sendable {
  public var version: Int
  public var deviceID: UUID
  public var deviceName: String
  /// HMAC klíčem zařízení přes výzvu od Macu; při párování prázdné.
  public var proof: Data?

  public init(version: Int = linkProtocolVersion, deviceID: UUID, deviceName: String, proof: Data? = nil) {
    self.version = version
    self.deviceID = deviceID
    self.deviceName = deviceName
    self.proof = proof
  }
}

public struct PairRequest: Codable, Equatable, Sendable {
  public var inviteID: UUID
  public var phoneID: UUID
  public var phoneName: String
  public var phoneNonce: Data
  /// Efemérní X25519 klíč; klíč zařízení se odvodí z výměny, nikdy nejde po síti.
  public var phoneKey: Data

  public init(inviteID: UUID, phoneID: UUID, phoneName: String, phoneNonce: Data, phoneKey: Data) {
    self.inviteID = inviteID
    self.phoneID = phoneID
    self.phoneName = phoneName
    self.phoneNonce = phoneNonce
    self.phoneKey = phoneKey
  }
}

public struct PairAccepted: Codable, Equatable, Sendable {
  public var macID: UUID
  public var macName: String

  public init(macID: UUID, macName: String) {
    self.macID = macID
    self.macName = macName
  }
}

public struct DisplayInfo: Codable, Equatable, Sendable, Identifiable {
  public var id: UInt32
  public var name: String
  public var width: Int
  public var height: Int
  public var thumbnail: Data?

  public init(id: UInt32, name: String, width: Int, height: Int, thumbnail: Data? = nil) {
    self.id = id
    self.name = name
    self.width = width
    self.height = height
    self.thumbnail = thumbnail
  }
}

/// Kde složka žije. Mac posílá složky všech knihoven, iPhone je ukazuje v jednom výběru.
public enum FolderKind: String, Codable, Sendable {
  case local, cloud, team
}

public struct FolderInfo: Codable, Equatable, Sendable, Identifiable {
  public var id: LibraryID
  public var name: String
  /// Nil pro složku, ID složky pro podsložku.
  public var parentFolderID: LibraryID?
  public var kind: FolderKind
  /// Název týmu u týmové složky.
  public var ownerName: String?
  /// Účet na Macu, když jich je víc.
  public var accountName: String?
  /// Smí se sem přidávat relace.
  public var writable: Bool

  public init(
    id: LibraryID, name: String, parentFolderID: LibraryID? = nil, kind: FolderKind = .local, ownerName: String? = nil,
    accountName: String? = nil, writable: Bool = true
  ) {
    self.id = id
    self.name = name
    self.parentFolderID = parentFolderID
    self.kind = kind
    self.ownerName = ownerName
    self.accountName = accountName
    self.writable = writable
  }
}

public struct SessionInfo: Codable, Equatable, Sendable, Identifiable {
  public var id: LibraryID
  public var title: String
  public var folderID: LibraryID?
  public var subfolderID: LibraryID?
  public var updatedAt: Date
  public var isOpenOnMac: Bool

  public init(
    id: LibraryID, title: String, folderID: LibraryID? = nil, subfolderID: LibraryID? = nil, updatedAt: Date,
    isOpenOnMac: Bool = false
  ) {
    self.id = id
    self.title = title
    self.folderID = folderID
    self.subfolderID = subfolderID
    self.updatedAt = updatedAt
    self.isOpenOnMac = isOpenOnMac
  }
}

public struct LibrarySnapshot: Codable, Equatable, Sendable {
  public var sessions: [SessionInfo]
  public var folders: [FolderInfo]

  public init(sessions: [SessionInfo], folders: [FolderInfo]) {
    self.sessions = sessions
    self.folders = folders
  }
}

public struct CaptureRequest: Codable, Equatable, Sendable {
  public var requestID: UUID
  public var seriesID: UUID
  public var displayID: UInt32
  public var target: SessionRef
  /// Jen výřez displeje; nil = celý displej. Starší Mac pole ignoruje.
  public var region: CaptureRegion?

  public init(
    requestID: UUID = UUID(), seriesID: UUID, displayID: UInt32, target: SessionRef, region: CaptureRegion? = nil
  ) {
    self.requestID = requestID
    self.seriesID = seriesID
    self.displayID = displayID
    self.target = target
    self.region = region
  }
}

public enum CaptureFailure: String, Codable, Sendable {
  case tooSoon, macLocked, noScreenPermission, displayGone, declinedOnMac, targetUnavailable, internalError
}

public struct CaptureResult: Codable, Equatable, Sendable {
  public var requestID: UUID
  public var failure: CaptureFailure?
  public var indexInSeries: Int
  public var thumbnail: Data?
  /// Výřez, který Mac opravdu vyfotil. Nil: celý displej (i starší Mac, který výřez nezná).
  public var region: CaptureRegion?

  public init(
    requestID: UUID, failure: CaptureFailure? = nil, indexInSeries: Int = 0, thumbnail: Data? = nil,
    region: CaptureRegion? = nil
  ) {
    self.requestID = requestID
    self.failure = failure
    self.indexInSeries = indexInSeries
    self.thumbnail = thumbnail
    self.region = region
  }
}

public enum ItemKind: String, Codable, Sendable {
  case screenshot, screenRecording
}

public struct ItemHeader: Codable, Equatable, Sendable {
  /// `PHAsset.localIdentifier`.
  public var id: String
  public var kind: ItemKind
  public var createdAt: Date
  public var byteCount: Int64
  public var sha256: Data
  public var fileExtension: String

  public init(id: String, kind: ItemKind, createdAt: Date, byteCount: Int64, sha256: Data, fileExtension: String) {
    self.id = id
    self.kind = kind
    self.createdAt = createdAt
    self.byteCount = byteCount
    self.sha256 = sha256
    self.fileExtension = fileExtension
  }
}

public struct BatchHeader: Codable, Equatable, Sendable {
  public var batchID: UUID
  public var target: SessionRef
  public var items: [ItemHeader]
  /// Položky, které iPhone nemohl poslat, třeba smazané z Fotek.
  public var missingItemIDs: [String]

  public init(batchID: UUID, target: SessionRef, items: [ItemHeader], missingItemIDs: [String] = []) {
    self.batchID = batchID
    self.target = target
    self.items = items
    self.missingItemIDs = missingItemIDs
  }
}

extension BatchHeader {
  public static let maxItems = 1000
  public static let maxItemBytes: Int64 = 4 << 30
  public static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "mov", "mp4"]
  /// Rozumný rozsah data pořízení; mimo něj by přetekl převod na milisekundy.
  public static let allowedDates = Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 4_102_444_800)

  /// Kontrola hlavičky od protistrany, než se podle ní cokoli zapíše.
  public var isValid: Bool {
    guard target.isWellFormed, items.count <= Self.maxItems, missingItemIDs.count <= Self.maxItems else { return false }
    guard Set(items.map(\.id)).count == items.count else { return false }
    return items.allSatisfy { item in
      !item.id.isEmpty && item.id.utf8.count <= 256 && item.byteCount >= 0 && item.byteCount <= Self.maxItemBytes
        && item.sha256.count == 32 && Self.allowedExtensions.contains(item.fileExtension.lowercased())
        && Self.allowedDates.contains(item.createdAt)
    }
  }
}

public struct ChunkHeader: Codable, Equatable, Sendable {
  public var batchID: UUID
  public var itemID: String
  public var offset: Int64

  public init(batchID: UUID, itemID: String, offset: Int64) {
    self.batchID = batchID
    self.itemID = itemID
    self.offset = offset
  }
}

/// Kolik bajtů které položky už Mac má. Podle toho iPhone naváže.
public struct ResumeState: Codable, Equatable, Sendable {
  public var batchID: UUID
  public var received: [String: Int64]

  public init(batchID: UUID, received: [String: Int64]) {
    self.batchID = batchID
    self.received = received
  }
}

public enum DeliveryNotice: String, Codable, Sendable {
  case sessionWasTrashed, folderMissing, subfolderMissing, duplicatesSkipped, itemsMissingOnPhone
}

public enum DeliveryFailure: String, Codable, Sendable {
  case unknownSession, noAccess, diskFull, checksumMismatch, internalError
}

public struct BatchResult: Codable, Equatable, Sendable {
  public var batchID: UUID
  public var sessionID: LibraryID?
  public var delivered: Int
  public var skippedDuplicates: Int
  public var notices: [DeliveryNotice]
  public var failure: DeliveryFailure?

  public init(
    batchID: UUID, sessionID: LibraryID?, delivered: Int, skippedDuplicates: Int = 0, notices: [DeliveryNotice] = [],
    failure: DeliveryFailure? = nil
  ) {
    self.batchID = batchID
    self.sessionID = sessionID
    self.delivered = delivered
    self.skippedDuplicates = skippedDuplicates
    self.notices = notices
    self.failure = failure
  }
}

public enum LinkErrorCode: String, Codable, Sendable {
  case versionMismatch, notPaired, badProof, inviteExpired, inviteUsed, pairingDeclined, malformed
}

/// Jedna zpráva protokolu. Data položek jdou mimo JSON v těle rámce.
public enum LinkMessage: Codable, Equatable, Sendable {
  case hello(Hello)
  case challenge(nonce: Data)
  case ready(macID: UUID, macName: String)
  case pairRequest(PairRequest)
  case pairChallenge(macNonce: Data, macKey: Data)
  case pairAccepted(PairAccepted)
  /// iPhone potvrdil ověřovací kód; Mac teprve teď nechá nový klíč platit.
  case pairConfirmed
  /// Mac uložil nový klíč; iPhone si ho teprve teď uloží taky.
  case pairFinished
  case listDisplays
  case displays([DisplayInfo])
  case listLibrary
  case library(LibrarySnapshot)
  case capture(CaptureRequest)
  case captureResult(CaptureResult)
  case finishSeries(seriesID: UUID)
  case batchBegin(BatchHeader)
  case resume(ResumeState)
  case chunk(ChunkHeader)
  case batchEnd(batchID: UUID)
  case batchResult(BatchResult)
  /// `macVersion` posílá Mac u `versionMismatch`; starší strana ho ignoruje.
  case error(LinkErrorCode, macVersion: Int? = nil)
}
