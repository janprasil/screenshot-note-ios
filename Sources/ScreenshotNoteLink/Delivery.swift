import Foundation

/// Stav knihovny na Macu, jak ho potřebuje rozhodnutí o doručení.
public struct DeliveryLibrary: Sendable {
  public struct Session: Sendable {
    public var id: UUID
    public var title: String
    public var folderID: UUID?
    public var subfolderID: UUID?
    public var trashed: Bool
    public var writable: Bool

    public init(id: UUID, title: String, folderID: UUID? = nil, subfolderID: UUID? = nil, trashed: Bool = false, writable: Bool = true) {
      self.id = id
      self.title = title
      self.folderID = folderID
      self.subfolderID = subfolderID
      self.trashed = trashed
      self.writable = writable
    }
  }

  public var sessions: [UUID: Session]
  /// Živé složky a podsložky; smazané nebo v koši tu nejsou.
  public var liveFolders: Set<UUID>
  /// Podsložka → složka, jen živé.
  public var liveSubfolders: [UUID: UUID]
  /// Relace v koši → náhradní relace, kterou pro ni Mac už založil.
  public var replacements: [UUID: UUID]
  /// Složky, kam uživatel nesmí přidávat (třeba bez práva v týmu).
  public var readOnlyFolders: Set<UUID>

  public init(sessions: [Session], liveFolders: Set<UUID>, liveSubfolders: [UUID: UUID], replacements: [UUID: UUID] = [:], readOnlyFolders: Set<UUID> = []) {
    self.sessions = Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, $0) })
    self.liveFolders = liveFolders
    self.liveSubfolders = liveSubfolders
    self.replacements = replacements
    self.readOnlyFolders = readOnlyFolders
  }
}

public enum DeliveryDecision: Equatable, Sendable {
  case append(sessionID: UUID, notices: [DeliveryNotice])
  case create(sessionID: UUID, title: String, folderID: UUID?, subfolderID: UUID?, notices: [DeliveryNotice])
  case reject(DeliveryFailure)
}

/// Kam uložit odloženou dávku. Relace a složky se hledají jen podle ID, nikdy podle názvu.
public enum DeliveryResolver {
  public static func resolve(_ target: SessionRef, in library: DeliveryLibrary, newID: () -> UUID = UUID.init) -> DeliveryDecision {
    switch target {
    case .existing(let id):
      guard let session = library.sessions[id] else { return .reject(.unknownSession) }
      return decide(for: session, library: library, newID: newID)

    case .new(let id, let title, let folderID, let subfolderID):
      // Opakované doručení stejné nové relace jen přidá položky.
      if let session = library.sessions[id] { return decide(for: session, library: library, newID: newID) }
      let place = placement(folderID: folderID, subfolderID: subfolderID, library: library)
      guard place.folder.map({ !library.readOnlyFolders.contains($0) }) ?? true else { return .reject(.noAccess) }
      return .create(sessionID: id, title: title, folderID: place.folder, subfolderID: place.subfolder, notices: place.notices)
    }
  }

  private static func decide(for session: DeliveryLibrary.Session, library: DeliveryLibrary, newID: () -> UUID) -> DeliveryDecision {
    guard session.writable else { return .reject(.noAccess) }
    guard session.trashed else { return .append(sessionID: session.id, notices: []) }
    // Další dávky do stejné relace v koši jdou do už založené náhrady.
    if let replacementID = library.replacements[session.id], let replacement = library.sessions[replacementID], !replacement.trashed, replacement.writable {
      return .append(sessionID: replacementID, notices: [.sessionWasTrashed])
    }
    // Relace v koši zůstane, kde je; položky dostane nová relace se stejným názvem.
    let place = placement(folderID: session.folderID, subfolderID: session.subfolderID, library: library)
    guard place.folder.map({ !library.readOnlyFolders.contains($0) }) ?? true else { return .reject(.noAccess) }
    return .create(sessionID: newID(), title: session.title, folderID: place.folder, subfolderID: place.subfolder, notices: [.sessionWasTrashed] + place.notices)
  }

  private static func placement(folderID: UUID?, subfolderID: UUID?, library: DeliveryLibrary) -> (folder: UUID?, subfolder: UUID?, notices: [DeliveryNotice]) {
    guard let folderID else { return (nil, nil, []) }
    guard library.liveFolders.contains(folderID) else { return (nil, nil, [.folderMissing]) }
    guard let subfolderID else { return (folderID, nil, []) }
    guard library.liveSubfolders[subfolderID] == folderID else { return (folderID, nil, [.subfolderMissing]) }
    return (folderID, subfolderID, [])
  }
}

/// Odfiltruje položky, které už relace má, podle ID z Fotek a otisku obsahu.
public struct ItemDeduplicator: Sendable {
  public struct Key: Hashable, Sendable {
    public var itemID: String
    public var sha256: Data
  }

  private var seen: Set<Key>

  public init(existing: [Key] = []) { seen = Set(existing) }

  /// Vrátí true, když je položka nová, a zapamatuje si ji.
  public mutating func admit(_ item: ItemHeader) -> Bool {
    seen.insert(Key(itemID: item.id, sha256: item.sha256)).inserted
  }
}

/// Hlídá minimální odstup mezi vzdálenými snímky.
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
