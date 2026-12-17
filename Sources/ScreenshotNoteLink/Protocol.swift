import Foundation

/// Protocol version. Raised on an incompatible change of messages.
/// Stable across versions: `hello`, `error` and the `v` parameter in the QR code and in Bonjour TXT.
public let linkProtocolVersion = 1

/// Which app to update when the protocol versions do not match.
public enum LinkOutdated: Equatable, Sendable {
  /// The Mac app is older.
  case macApp
  /// The iPhone app is older.
  case phoneApp
  /// The other side's version is unknown.
  case unknown

  /// Nil when the versions match. The Mac reports its version since protocol 1; without it, for a newer iPhone the Mac
  /// is older.
  public static func between(phone: Int, mac: Int?) -> LinkOutdated? {
    guard let mac else { return phone > 1 ? .macApp : .unknown }
    if mac == phone { return nil }
    return mac < phone ? .macApp : .phoneApp
  }
}

/// Minimum interval between remote shots. Both the Mac and the iPhone enforce it.
public let minimumCaptureInterval: TimeInterval = 0.25

/// ID of a session, folder or subfolder as the Mac keeps it (UUID, "default", a relative path for a local subfolder).
public typealias LibraryID = String

/// Target of shots: an existing session, or a new session with an ID generated on the iPhone.
public enum SessionRef: Codable, Equatable, Sendable {
  case existing(id: LibraryID)
  case new(id: LibraryID, title: String, folderID: LibraryID?, subfolderID: LibraryID?)

  public var id: LibraryID {
    switch self {
    case .existing(let id), .new(let id, _, _, _): return id
    }
  }

  /// A new session has an ID from the iPhone, always a UUID; other IDs the Mac only looks up and never builds a path
  /// from.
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
  /// HMAC with the device key over the challenge from the Mac; empty during pairing.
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
  /// Ephemeral X25519 key; the device key is derived from the exchange and never crosses the network.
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

/// Where a folder lives. The Mac sends folders of all libraries, the iPhone shows them in one picker.
public enum FolderKind: String, Codable, Sendable {
  case local, cloud, team
}

public struct FolderInfo: Codable, Equatable, Sendable, Identifiable {
  public var id: LibraryID
  public var name: String
  /// Nil for a folder, the folder ID for a subfolder.
  public var parentFolderID: LibraryID?
  public var kind: FolderKind
  /// Team name for a team folder.
  public var ownerName: String?
  /// Account on the Mac when there are several.
  public var accountName: String?
  /// Sessions may be added here.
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
  /// Only a region of the display; nil = the whole display. An older Mac ignores the field.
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
  /// The region the Mac actually captured. Nil: the whole display (also an older Mac that does not know regions).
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
  /// Items the iPhone could not send, for example deleted from Photos.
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
  /// Sensible range of the capture date; outside it the conversion to milliseconds would overflow.
  public static let allowedDates = Date(timeIntervalSince1970: 0)...Date(timeIntervalSince1970: 4_102_444_800)

  /// Check of the header from the other side before anything is written based on it.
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

/// How many bytes of which items the Mac already has. The iPhone continues from there.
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

/// One protocol message. Item data goes outside the JSON, in the frame body.
public enum LinkMessage: Codable, Equatable, Sendable {
  case hello(Hello)
  case challenge(nonce: Data)
  case ready(macID: UUID, macName: String)
  case pairRequest(PairRequest)
  case pairChallenge(macNonce: Data, macKey: Data)
  case pairAccepted(PairAccepted)
  /// The iPhone confirmed the verification code; only now does the Mac let the new key apply.
  case pairConfirmed
  /// The Mac saved the new key; only now does the iPhone save it too.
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
  /// The Mac sends `macVersion` with `versionMismatch`; an older side ignores it.
  case error(LinkErrorCode, macVersion: Int? = nil)
}
