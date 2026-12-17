import Foundation

/// Library state on the Mac, as the delivery decision needs it.
public struct DeliveryLibrary: Sendable {
  public struct Session: Sendable {
    public var id: LibraryID
    public var title: String
    public var folderID: LibraryID?
    public var subfolderID: LibraryID?
    public var trashed: Bool
    public var writable: Bool

    public init(
      id: LibraryID, title: String, folderID: LibraryID? = nil, subfolderID: LibraryID? = nil, trashed: Bool = false,
      writable: Bool = true
    ) {
      self.id = id
      self.title = title
      self.folderID = folderID
      self.subfolderID = subfolderID
      self.trashed = trashed
      self.writable = writable
    }
  }

  public var sessions: [LibraryID: Session]
  /// Live folders and subfolders; deleted or trashed ones are not here.
  public var liveFolders: Set<LibraryID>
  /// Subfolder → folder, live only.
  public var liveSubfolders: [LibraryID: LibraryID]
  /// Session in the trash → replacement session the Mac already created for it.
  public var replacements: [LibraryID: LibraryID]
  /// Folders the user may not add to (for example without the right in a team).
  public var readOnlyFolders: Set<LibraryID>

  public init(
    sessions: [Session], liveFolders: Set<LibraryID>, liveSubfolders: [LibraryID: LibraryID],
    replacements: [LibraryID: LibraryID] = [:], readOnlyFolders: Set<LibraryID> = []
  ) {
    self.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
    self.liveFolders = liveFolders
    self.liveSubfolders = liveSubfolders
    self.replacements = replacements
    self.readOnlyFolders = readOnlyFolders
  }
}

public enum DeliveryDecision: Equatable, Sendable {
  case append(sessionID: LibraryID, notices: [DeliveryNotice])
  case create(
    sessionID: LibraryID, title: String, folderID: LibraryID?, subfolderID: LibraryID?, notices: [DeliveryNotice])
  case reject(DeliveryFailure)
}

/// Where to store a deferred batch. Sessions and folders are looked up by ID only, never by name.
public enum DeliveryResolver {
  public static func resolve(
    _ target: SessionRef, in library: DeliveryLibrary, newID: () -> LibraryID = { UUID().uuidString }
  ) -> DeliveryDecision {
    switch target {
    case .existing(let id):
      guard let session = library.sessions[id] else { return .reject(.unknownSession) }
      return decide(for: session, library: library, newID: newID)

    case .new(let id, let title, let folderID, let subfolderID):
      // Repeated delivery to the same new session only adds items.
      if let session = library.sessions[id] { return decide(for: session, library: library, newID: newID) }
      let place = placement(folderID: folderID, subfolderID: subfolderID, library: library)
      guard place.folder.map({ !library.readOnlyFolders.contains($0) }) ?? true else { return .reject(.noAccess) }
      return .create(
        sessionID: id, title: title, folderID: place.folder, subfolderID: place.subfolder, notices: place.notices)
    }
  }

  private static func decide(for session: DeliveryLibrary.Session, library: DeliveryLibrary, newID: () -> LibraryID)
    -> DeliveryDecision
  {
    guard session.writable else { return .reject(.noAccess) }
    guard session.trashed else { return .append(sessionID: session.id, notices: []) }
    // Further batches into the same trashed session go to the replacement already created.
    if let replacementID = library.replacements[session.id], let replacement = library.sessions[replacementID],
      !replacement.trashed, replacement.writable
    {
      return .append(sessionID: replacementID, notices: [.sessionWasTrashed])
    }
    // The trashed session stays where it is; a new session with the same title gets the items.
    let place = placement(folderID: session.folderID, subfolderID: session.subfolderID, library: library)
    guard place.folder.map({ !library.readOnlyFolders.contains($0) }) ?? true else { return .reject(.noAccess) }
    return .create(
      sessionID: newID(), title: session.title, folderID: place.folder, subfolderID: place.subfolder,
      notices: [.sessionWasTrashed] + place.notices)
  }

  private static func placement(folderID: LibraryID?, subfolderID: LibraryID?, library: DeliveryLibrary) -> (
    folder: LibraryID?, subfolder: LibraryID?, notices: [DeliveryNotice]
  ) {
    guard let folderID else { return (nil, nil, []) }
    guard library.liveFolders.contains(folderID) else { return (nil, nil, [.folderMissing]) }
    guard let subfolderID else { return (folderID, nil, []) }
    guard library.liveSubfolders[subfolderID] == folderID else { return (folderID, nil, [.subfolderMissing]) }
    return (folderID, subfolderID, [])
  }
}

/// Filters out items the session already has, by Photos ID and content fingerprint.
public struct ItemDeduplicator: Sendable {
  public struct Key: Hashable, Sendable {
    public var itemID: String
    public var sha256: Data
  }

  private var seen: Set<Key>

  public init(existing: [Key] = []) { seen = Set(existing) }

  /// Returns true when the item is new, and remembers it.
  public mutating func admit(_ item: ItemHeader) -> Bool {
    seen.insert(Key(itemID: item.id, sha256: item.sha256)).inserted
  }
}

/// Keeps the minimum interval between remote shots.
public struct CaptureThrottle: Sendable {
  private var last: Date?
  public let interval: TimeInterval

  public init(interval: TimeInterval = minimumCaptureInterval) { self.interval = interval }

  public mutating func allow(at now: Date = Date()) -> Bool {
    if let last, now.timeIntervalSince(last) < interval { return false }
    last = now
    return true
  }
}
