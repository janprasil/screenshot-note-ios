import Photos
import ScreenshotNoteLink
import SwiftUI

/// Session picker: new (the Mac sets name and folder) or existing. The session open on the Mac is on top.
struct SessionPicker: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  var dismissOnPick = true
  /// The currently selected target; highlighted.
  var selected: SessionRef?
  var onPick: (SessionRef, String) -> Void
  @State private var query = ""

  var body: some View {
    List {
      if query.isEmpty {
        Section {
          Button {
            pick(SessionRef.newSession(), String(localized: "common.newSession", defaultValue: "New session"))
          } label: {
            HStack(spacing: 12) {
              Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(Color.snAccent)
              VStack(alignment: .leading, spacing: 4) {
                Text("common.newSession").font(.headline).foregroundStyle(
                  isSelected(nil) ? Color.snAccent : Color.snText)
                Text("sessionPicker.setNameFolderMac").font(.footnote).foregroundStyle(Color.snMuted)
              }
            }
          }
          .accessibilityAddTraits(isSelected(nil) ? .isSelected : [])
        }
      }
      let sessions = filteredSessions()
      Section {
        if sessions.isEmpty && !query.isEmpty { Text("sessionPicker.nothingFound").foregroundStyle(Color.snMuted) }
        ForEach(sessions) { s in
          Button {
            pick(.existing(id: s.id), s.title)
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(s.title).font(.headline).foregroundStyle(isSelected(s.id) ? Color.snAccent : Color.snText)
              HStack(spacing: 6) {
                badge(for: folderOf(s))
                Text(
                  path(s)
                    + (s.isOpenOnMac
                      ? " · " + String(localized: "sessionPicker.openMac", defaultValue: "open on Mac") : "")
                ).font(.footnote)
                  .foregroundStyle(Color.snMuted).lineLimit(1)
              }
            }
          }
          .accessibilityAddTraits(isSelected(s.id) ? .isSelected : [])
        }
      }
    }
    .searchable(text: $query, prompt: "sessionPicker.searchSessionsFoldersTeams")
    .navigationTitle("sessionPicker.whereRecord")
    .task { await model.refreshLibrary() }
  }

  func pick(_ ref: SessionRef, _ title: String) {
    onPick(ref, title)
    if dismissOnPick { dismiss() }
  }

  /// nil = new session.
  func isSelected(_ id: LibraryID?) -> Bool {
    switch selected {
    case .new?: return id == nil
    case .existing(let current)?: return sameSession(id, current)
    case nil: return false
    }
  }

  // MARK: Data

  var folders: [LibraryID: FolderInfo] { Dictionary(uniqueKeysWithValues: model.library.folders.map { ($0.id, $0) }) }

  func folderOf(_ s: SessionInfo) -> FolderInfo? { (s.subfolderID ?? s.folderID).flatMap { folders[$0] } }

  /// Sessions from all libraries in one list, only where adding is allowed. The one open on the Mac first.
  func filteredSessions() -> [SessionInfo] {
    model.library.sessions
      .filter { folderOf($0)?.writable ?? true }
      .filter { matches([$0.title, path($0), label(for: folderOf($0))]) }
      .sorted { ($0.isOpenOnMac ? 1 : 0, $0.updatedAt) > ($1.isOpenOnMac ? 1 : 0, $1.updatedAt) }
  }

  func matches(_ fields: [String]) -> Bool {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return true }
    return fields.contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
  }

  func path(_ s: SessionInfo) -> String {
    let names = [s.folderID, s.subfolderID].compactMap { id in id.flatMap { folders[$0]?.name } }
    return names.isEmpty
      ? String(localized: "sessionPicker.noFolder", defaultValue: "No folder") : names.joined(separator: " › ")
  }

  // MARK: Appearance

  func label(for f: FolderInfo?) -> String {
    let base: String
    switch f?.kind ?? .local {
    case .local: base = String(localized: "sessionPicker.local", defaultValue: "Local")
    case .cloud: base = "Cloud"  // not localized: same word in every language
    case .team: base = f?.ownerName ?? String(localized: "sessionPicker.team", defaultValue: "Team")
    }
    return [base, f?.accountName].compactMap { $0 }.joined(separator: " · ")
  }

  func badge(for f: FolderInfo?) -> some View {
    let kind = f?.kind ?? .local
    return Label(label(for: f), systemImage: kind.symbol)
      .labelStyle(.titleAndIcon)
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 6).padding(.vertical, 2)
      // All libraries in the same gray; purple belongs to the selected session.
      .background(Color.snSecondary, in: Capsule())
      .foregroundStyle(Color.snMuted)
  }
}

extension SessionRef {
  /// New session without name and folder; the user sets both on the Mac.
  static func newSession() -> SessionRef {
    // Lower case like the IDs the Mac sends.
    .new(id: UUID().uuidString.lowercased(), title: "", folderID: nil, subfolderID: nil)
  }
}

extension FolderKind {
  var symbol: String {
    switch self {
    case .local: "internaldrive";
    case .cloud: "icloud";
    case .team: "person.2"
    }
  }
}
