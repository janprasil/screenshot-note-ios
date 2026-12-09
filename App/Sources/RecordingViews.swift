import Photos
import ScreenshotNoteLink
import SwiftUI

/// Výběr existující relace, nebo nové relace ve složce.
struct SessionPicker: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  var dismissOnPick = true
  var onPick: (SessionRef, String) -> Void
  @State private var mode = 0
  @State private var title = "Test \(Date().formatted(date: .abbreviated, time: .omitted))"
  @State private var folder: FolderInfo?
  @State private var query = ""

  var body: some View {
    List {
      Picker("Typ relace", selection: $mode) {
        Text("Existující relace").tag(0)
        Text("Nová relace").tag(1)
      }
      .pickerStyle(.segmented)
      .listRowBackground(Color.clear)

      if mode == 0 {
        let sessions = filteredSessions()
        if sessions.isEmpty { Text(query.isEmpty ? "Na Macu zatím nejsou žádné relace." : "Nic nenalezeno.").foregroundStyle(Color.snMuted) }
        ForEach(sessions) { s in
          Button {
            onPick(.existing(id: s.id), s.title)
            if dismissOnPick { dismiss() }
          } label: {
            VStack(alignment: .leading, spacing: 4) {
              Text(s.title).font(.headline).foregroundStyle(Color.snText)
              HStack(spacing: 6) {
                badge(for: folderOf(s))
                Text(path(s) + (s.isOpenOnMac ? " · " + String(localized: "otevřená na Macu") : "")).font(.footnote).foregroundStyle(Color.snMuted).lineLimit(1)
              }
            }
          }
        }
      } else {
        Section("Název relace") { TextField("Název", text: $title) }
        Section("Složka") {
          if query.isEmpty {
            Button { folder = nil } label: { row(nil, depth: 0, selected: folder == nil) }
          }
          ForEach(orderedFolders(), id: \.0.id) { f, depth in
            Button { folder = f } label: { row(f, depth: depth, selected: folder?.id == f.id) }
          }
        }
        Button("Použít") {
          let top = folder.map { $0.parentFolderID ?? $0.id }
          let sub = folder?.parentFolderID == nil ? nil : folder?.id
          onPick(.new(id: UUID().uuidString, title: title, folderID: top, subfolderID: sub), title)
          if dismissOnPick { dismiss() }
        }
        .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    .searchable(text: $query, prompt: mode == 0 ? "Hledat relaci, složku, tým" : "Hledat složku, tým")
    .navigationTitle("Kam nahrávat?")
    .task { await model.refreshLibrary() }
  }

  // MARK: Data

  var folders: [LibraryID: FolderInfo] { Dictionary(uniqueKeysWithValues: model.library.folders.map { ($0.id, $0) }) }

  func folderOf(_ s: SessionInfo) -> FolderInfo? { (s.subfolderID ?? s.folderID).flatMap { folders[$0] } }

  /// Relace ze všech knihoven v jednom seznamu, jen tam, kam se smí přidávat.
  func filteredSessions() -> [SessionInfo] {
    model.library.sessions
      .filter { folderOf($0)?.writable ?? true }
      .filter { matches([$0.title, path($0), label(for: folderOf($0))]) }
      .sorted { $0.updatedAt > $1.updatedAt }
  }

  func orderedFolders() -> [(FolderInfo, Int)] {
    let writable = model.library.folders.filter(\.writable)
    let tops = writable.filter { $0.parentFolderID == nil }.sorted { ($0.kind.order, $0.ownerName ?? "", $0.name) < ($1.kind.order, $1.ownerName ?? "", $1.name) }
    let tree = tops.flatMap { top in
      [(top, 0)] + writable.filter { $0.parentFolderID == top.id }.sorted { $0.name < $1.name }.map { ($0, 1) }
    }
    guard !query.isEmpty else { return tree }
    // Při hledání ploše; podsložka nese název nadřazené složky v cestě.
    return tree.filter { f, _ in matches([f.name, f.parentFolderID.flatMap { folders[$0]?.name } ?? "", label(for: f)]) }.map { ($0.0, 0) }
  }

  func matches(_ fields: [String]) -> Bool {
    let q = query.trimmingCharacters(in: .whitespaces)
    guard !q.isEmpty else { return true }
    return fields.contains { $0.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
  }

  func path(_ s: SessionInfo) -> String {
    let names = [s.folderID, s.subfolderID].compactMap { id in id.flatMap { folders[$0]?.name } }
    return names.isEmpty ? String(localized: "Bez složky") : names.joined(separator: " › ")
  }

  // MARK: Vzhled

  func label(for f: FolderInfo?) -> String {
    let base: String
    switch f?.kind ?? .local {
    case .local: base = String(localized: "Lokální")
    case .cloud: base = "Cloud"
    case .team: base = f?.ownerName ?? String(localized: "Tým")
    }
    return [base, f?.accountName].compactMap { $0 }.joined(separator: " · ")
  }

  func badge(for f: FolderInfo?) -> some View {
    let kind = f?.kind ?? .local
    return Label(label(for: f), systemImage: kind.symbol)
      .labelStyle(.titleAndIcon)
      .font(.caption2.weight(.semibold))
      .padding(.horizontal, 6).padding(.vertical, 2)
      .background(kind == .team ? Color.snAccent.opacity(0.14) : Color.snSecondary, in: Capsule())
      .foregroundStyle(kind == .team ? Color.snAccent : Color.snMuted)
  }

  func row(_ f: FolderInfo?, depth: Int, selected: Bool) -> some View {
    HStack {
      Image(systemName: "folder").foregroundStyle(Color.snAccent)
      Text(f?.name ?? String(localized: "Bez složky")).foregroundStyle(Color.snText)
      Spacer()
      if depth == 0 { badge(for: f) }
      if selected { Image(systemName: "checkmark").foregroundStyle(Color.snAccent) }
    }
    .padding(.leading, CGFloat(depth) * 24)
  }
}

extension FolderKind {
  var order: Int { switch self { case .cloud: 0; case .team: 1; case .local: 2 } }
  var symbol: String { switch self { case .local: "internaldrive"; case .cloud: "icloud"; case .team: "person.2" } }
}

struct RecordSetupView: View {
  @EnvironmentObject var model: AppModel
  @State private var askPhotos = false
  @State private var picked: (ref: SessionRef, title: String)?
  @State private var chooseStart = false

  var body: some View {
    SessionPicker(dismissOnPick: false) { ref, title in
      picked = (ref, title)
      if CaptureLibrary.access == .full { chooseStart = true } else { askPhotos = true }
    }
    .navigationDestination(isPresented: $chooseStart) {
      if let picked { StartPointView(target: picked.ref, title: picked.title) }
    }
    .sheet(isPresented: $askPhotos) { PhotosAccessView { askPhotos = false; chooseStart = true } }
  }
}

/// Začátek nahrávání: teď, nebo až hodinu zpět, když ho někdo zapomněl zapnout.
struct StartPointView: View {
  @EnvironmentObject var model: AppModel
  let target: SessionRef
  let title: String
  @State private var minutesBack = 0
  @State private var found: (shots: Int, recordings: Int) = (0, 0)
  @State private var go = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 30)) { context in
      VStack(spacing: 20) {
        VStack(spacing: 6) {
          Text("Od kdy nahrávat?").font(.system(size: 28, weight: .bold))
          Text("Zapomněl jsi nahrávání zapnout? Otoč minutku zpátky, nejvýš o hodinu.")
            .multilineTextAlignment(.center).foregroundStyle(Color.snMuted)
        }
        RewindDial(minutes: $minutesBack)
          .frame(width: 260, height: 260)
          .padding(.vertical, 4)
        VStack(spacing: 4) {
          Text(minutesBack == 0 ? "Od teď" : "Od \(start(at: context.date).formatted(date: .omitted, time: .shortened))")
            .font(.title2.bold())
          Text(foundText).font(.subheadline).foregroundStyle(Color.snMuted)
        }
        HStack(spacing: 8) {
          ForEach([0, 5, 15, 30, 60], id: \.self) { m in
            Button(m == 0 ? "Teď" : "−\(m) min") { withAnimation(.snappy) { minutesBack = m } }
              .font(.footnote.weight(.semibold))
              .padding(.horizontal, 10).frame(height: 32)
              .background(minutesBack == m ? Color.snAccent : Color.snSecondary, in: Capsule())
              .foregroundStyle(minutesBack == m ? Color.white : Color.snText)
          }
        }
        Spacer()
        Button(minutesBack == 0 ? "Začít nahrávat" : "Pokračovat v nahrávání") {
          model.startRecording(target: target, title: title, startedAt: start(at: Date()))
          go = true
        }
        .buttonStyle(PrimaryButton())
      }
      .padding(.top, 8)
    }
    .screen()
    .navigationDestination(isPresented: $go) { RecordingView() }
    .task(id: minutesBack) { count() }
  }

  func start(at now: Date) -> Date { now.addingTimeInterval(-Double(minutesBack) * 60) }

  var foundText: String {
    guard minutesBack > 0 else { return String(localized: "Započítá se všechno od teď.") }
    if found.shots + found.recordings == 0 { return String(localized: "Za tu dobu ve Fotkách nic není.") }
    var parts: [String] = []
    if found.shots > 0 { parts.append(String(localized: "\(found.shots) screenshotů")) }
    if found.recordings > 0 { parts.append(String(localized: "\(found.recordings) záznamů")) }
    let list = parts.joined(separator: String(localized: " a "))
    return String(localized: "Už teď zahrne \(list).")
  }

  func count() {
    guard minutesBack > 0, CaptureLibrary.access == .full else { found = (0, 0); return }
    let assets = CaptureLibrary.captures(from: start(at: Date()), to: Date())
    let recordings = assets.filter { CaptureLibrary.kind(of: $0) == .screenRecording }.count
    found = (assets.count - recordings, recordings)
  }
}

/// Kuchyňská minutka: tažením po kruhu se nastaví 0–60 minut zpět.
struct RewindDial: View {
  @Binding var minutes: Int
  private let feedback = UISelectionFeedbackGenerator()

  var body: some View {
    GeometryReader { geo in
      let size = min(geo.size.width, geo.size.height)
      let radius = size / 2
      ZStack {
        Circle().fill(Color.snSurface).shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        Circle().stroke(Color.snBorder, lineWidth: 1)
        // Výseč nastaveného času.
        Circle()
          .trim(from: 0, to: CGFloat(minutes) / 60)
          .stroke(Color.snAccent.opacity(0.18), style: StrokeStyle(lineWidth: radius * 0.5))
          .rotationEffect(.degrees(-90))
          .scaleEffect(x: -1)
          .padding(radius * 0.25)
        ForEach(0..<60, id: \.self) { m in
          Rectangle()
            .fill(m % 5 == 0 ? Color.snText : Color.snMuted.opacity(0.6))
            .frame(width: m % 5 == 0 ? 3 : 1.5, height: m % 5 == 0 ? 12 : 6)
            .offset(y: -radius + (m % 5 == 0 ? 14 : 11))
            .rotationEffect(.degrees(-Double(m) * 6))
        }
        ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { m in
          Text(m == 0 ? "0" : "\(m)")
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.snText)
            .position(point(minute: m, radius: radius - 36, center: CGPoint(x: radius, y: radius)))
        }
        // Ručička.
        Capsule()
          .fill(Color.snAccent)
          .frame(width: 6, height: radius - 54)
          .offset(y: -(radius - 54) / 2)
          .rotationEffect(.degrees(-Double(minutes) * 6))
        Circle().fill(Color.snAccent).frame(width: 18, height: 18)
        Text(minutes == 0 ? "teď" : "−\(minutes) min")
          .font(.system(size: 17, weight: .bold).monospacedDigit())
          .foregroundStyle(Color.snAccent)
          .offset(y: radius * 0.32)
      }
      .frame(width: size, height: size)
      .contentShape(Circle())
      .gesture(DragGesture(minimumDistance: 0).onChanged { value in
        let m = RewindDialMath.minutes(dx: value.location.x - radius, dy: value.location.y - radius, current: minutes)
        if m != minutes {
          feedback.selectionChanged()
          minutes = m
        }
      })
      .accessibilityElement()
      .accessibilityLabel("Začátek nahrávání")
      .accessibilityValue(minutes == 0 ? Text("teď") : Text("před \(minutes) minutami"))
      .accessibilityAdjustableAction { dir in
        switch dir {
        case .increment: minutes = RewindDialMath.adjusted(minutes, increment: true)
        case .decrement: minutes = RewindDialMath.adjusted(minutes, increment: false)
        @unknown default: break
        }
      }
    }
    .aspectRatio(1, contentMode: .fit)
  }

  // Čísla jdou proti směru hodinek, jako při otáčení minutky zpět.
  func point(minute: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
    let a = -Double(minute) * 6 * .pi / 180
    return CGPoint(x: center.x + radius * sin(a), y: center.y - radius * cos(a))
  }
}

struct PhotosAccessView: View {
  var onDone: () -> Void
  @State private var access = CaptureLibrary.access

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(access == .limited ? "Vidíme jen vybrané fotky" : access == .denied ? "Bez Fotek nahrávání nejde" : "Přístup k Fotkám")
        .font(.system(size: 28, weight: .bold))
      Text(access == .undetermined
           ? "Po ukončení nahrávání vybereme z Fotek screenshoty a záznamy obrazovky z té doby. Zvol „Povolit plný přístup“, s výběrem jen některých fotek nové screenshoty neuvidíme."
           : "Nové screenshoty do výběru nepatří, takže je po nahrávání nenajdeme. Povol v Nastavení plný přístup.")
        .foregroundStyle(Color.snMuted)
      Spacer()
      Button(access == .undetermined ? "Pokračovat" : "Otevřít Nastavení") {
        if access == .undetermined {
          Task { access = await CaptureLibrary.requestAccess(); if access == .full { onDone() } }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
      }
      .buttonStyle(PrimaryButton())
      Button("Teď ne") { onDone() }.frame(maxWidth: .infinity, minHeight: 44)
    }
    .padding(24)
    .background(Color.snBackground)
  }
}

struct RecordingView: View {
  @EnvironmentObject var model: AppModel
  /// Z připomínky „Dokončit“ se otevře rovnou kontrola.
  var reviewOnAppear = false
  @State private var review = false
  @State private var reviewOpened = false

  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { context in
      VStack(alignment: .leading, spacing: 18) {
        if let ended = model.recording?.endedAt {
          Label("Ukončeno v \(ended.formatted(date: .omitted, time: .shortened))", systemImage: "stop.circle.fill")
            .font(.subheadline.weight(.semibold)).foregroundStyle(Color.snHeroCTA)
        } else {
          Label("Nahrávání běží", systemImage: "circle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Color.snRecord)
        }
        Text(elapsed(at: context.date)).font(.system(size: 64, weight: .bold).monospacedDigit())
        VStack(alignment: .leading, spacing: 2) {
          Text("Do relace").font(.footnote).opacity(0.75)
          Text(model.recording?.targetTitle ?? "").font(.title2.bold())
        }
        Text(model.recording?.endedAt != nil
             ? "Nahrávání jsi ukončil na zamčené obrazovce. Zkontroluj, co poslat do Macu. Když budeš pokračovat, započítají se i snímky pořízené mezitím."
             : "Teď přepni do své appky. Screenshot: boční tlačítko + zvýšení hlasitosti. Záznam obrazovky: Ovládací centrum. Tahle appka nemusí běžet.")
          .font(.subheadline).opacity(0.8)
          .padding(16).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
        Spacer()
        Button(model.recording?.endedAt != nil ? "Zkontrolovat" : "Ukončit a zkontrolovat") { review = true }
          .buttonStyle(PrimaryButton(fill: .snHeroCTA, text: .snHero))
        Button("Zrušit nahrávání") { model.cancelRecording(); model.popToRoot() }
          .frame(maxWidth: .infinity, minHeight: 44).foregroundStyle(Color.snHeroCTA)
      }
      .padding(20)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      .background(Color.snHero)
      .foregroundStyle(.white)
    }
    .navigationBarBackButtonHidden()
    .navigationDestination(isPresented: $review) { ReviewView() }
    .onAppear {
      model.recordingScreens += 1
      // Po návratu z kontroly se znovu neotevře.
      if reviewOnAppear && !reviewOpened { reviewOpened = true; review = true }
    }
    .onDisappear { model.recordingScreens = max(0, model.recordingScreens - 1) }
  }

  func elapsed(at now: Date) -> String {
    // Ukončené nahrávání má čas zastavený.
    let end = model.recording?.endedAt ?? now
    let s = max(0, Int(end.timeIntervalSince(model.recording?.startedAt ?? end)))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
  }
}

struct ReviewView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var assets: [PHAsset] = []
  @State private var excluded: Set<String> = []
  @State private var loaded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if loaded && assets.isEmpty {
        Text("Z nahrávání tu nic není").font(.system(size: 28, weight: .bold))
        Text("Ve Fotkách jsme nenašli žádný screenshot ani záznam obrazovky. Možná jsi ho v náhledu smazal, nebo appka vidí jen vybrané fotky.")
          .foregroundStyle(Color.snMuted)
        Spacer()
        Button("Pokračovat v nahrávání") { model.resumeRecording(); dismiss() }.buttonStyle(PrimaryButton())
        Button("Ukončit bez odeslání") { model.cancelRecording(); popToRoot() }.frame(maxWidth: .infinity, minHeight: 44)
      } else {
        Text("Odškrtni, co do relace nepatří, třeba soukromou zprávu.").foregroundStyle(Color.snMuted)
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(assets, id: \.localIdentifier) { a in
              Thumb(asset: a, on: !excluded.contains(a.localIdentifier))
                .onTapGesture { toggle(a.localIdentifier) }
            }
          }
        }
        let n = assets.count - excluded.count
        Button(n > 0 ? "Poslat \(n) z \(assets.count) do Macu" : "Nic není vybráno") {
          model.finishRecording(sending: assets.filter { !excluded.contains($0.localIdentifier) })
          popToRoot()
        }
        .buttonStyle(PrimaryButton())
        .disabled(n == 0)
        Button("Pokračovat v nahrávání") { model.resumeRecording(); dismiss() }.frame(maxWidth: .infinity, minHeight: 44)
      }
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("Co poslat?")
    .toolbar {
      if !assets.isEmpty {
        Button(excluded.isEmpty ? "Zrušit výběr" : "Vybrat vše") {
          excluded = excluded.isEmpty ? Set(assets.map(\.localIdentifier)) : []
        }
      }
    }
    .onAppear { model.reviewVisible = true }
    .onDisappear { model.reviewVisible = false }
    .task {
      if CaptureLibrary.access == .undetermined { _ = await CaptureLibrary.requestAccess() }
      assets = model.capturesSinceStart()
      loaded = true
    }
  }

  func toggle(_ id: String) {
    if excluded.contains(id) { excluded.remove(id) } else { excluded.insert(id) }
  }

  func popToRoot() { model.popToRoot() }
}

struct Thumb: View {
  let asset: PHAsset
  let on: Bool
  @State private var image: UIImage?

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.snSecondary
      if let image { Image(uiImage: image).resizable().scaledToFill() }
      Image(systemName: on ? "checkmark.circle.fill" : "circle")
        .font(.title3).foregroundStyle(on ? Color.snPrimary : Color.white).background(Circle().fill(Color.white).padding(2)).padding(5)
      if asset.mediaType == .video {
        Label(duration, systemImage: "play.fill").font(.caption2.weight(.semibold)).foregroundStyle(.white)
          .padding(.horizontal, 6).padding(.vertical, 2).background(Color.snHero.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(5)
      }
    }
    .frame(height: 168)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.snPrimary : Color.snBorder, lineWidth: 2))
    .opacity(on ? 1 : 0.5)
    .accessibilityElement()
    .accessibilityLabel(asset.mediaType == .video ? Text("Záznam obrazovky") : Text("Screenshot"))
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .task { image = await CaptureLibrary.thumbnail(asset, size: CGSize(width: 240, height: 500)) }
  }

  var duration: String {
    let s = Int(asset.duration.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}

struct QueueView: View {
  @EnvironmentObject var model: AppModel
  /// Dávka, pro kterou se vybírá relace na připojeném Macu.
  @State private var picking: Pick?
  /// Dávka možná už je na jiném Macu; před přesměrováním se ptá.
  @State private var confirming: Pick?

  struct Pick: Hashable, Identifiable {
    let batchID: UUID
    let macID: UUID
    var id: UUID { batchID }
  }

  var body: some View {
    List {
      if let p = model.sendProgress {
        Section("Odesílám") {
          ProgressView(value: Double(p.sent), total: Double(max(p.total, 1)))
          Text("Nech appku otevřenou, dokud přenos neskončí. Když ji zavřeš, naváže se tam, kde přestal.")
            .font(.footnote).foregroundStyle(Color.snMuted)
        }
      }
      ForEach(model.queue.reversed()) { b in
        VStack(alignment: .leading, spacing: 6) {
          Text(verbatim: b.targetTitle + " · " + String(localized: "\(b.assetIDs.count) položek")).font(.headline)
          Text(describe(b)).font(.footnote).foregroundStyle(b.result?.notices.isEmpty == false || b.status == .failed ? Color.snWarning : Color.snMuted)
          if let mac = model.connectedMac, b.status == .failed || (b.status == .waiting && b.macID != mac.macID) {
            // Jiná relace nebo jiný Mac: vybírá se na Macu, který je teď připojený.
            Button(b.macID != mac.macID ? "Poslat do Macu \(mac.macName)" : "Vybrat jinou relaci") {
              let pick = Pick(batchID: b.id, macID: mac.macID)
              // Jiný Mac mohl dávku přijmout bez odpovědi; jen Mac, který odpověděl chybou, ji určitě nemá.
              let maybeElsewhere = (b.attemptedOn ?? []).contains { $0 != mac.macID && !(b.status == .failed && $0 == b.macID) }
              if maybeElsewhere { confirming = pick } else { picking = pick }
            }
            .buttonStyle(.borderless)
            .font(.footnote.weight(.semibold))
          }
          if b.status == .failed, b.macID == model.connectedMac?.macID, retryable(b) {
            Button("Zkusit znovu") { model.retarget(b.id, macID: b.macID, target: b.target, title: b.targetTitle) }
              .buttonStyle(.borderless)
              .font(.footnote.weight(.semibold))
          }
        }
        .swipeActions {
          if b.status != .sending {
            Button("Smazat", role: .destructive) { model.removeQueued(b.id) }
          }
        }
      }
      if model.queue.isEmpty { Text("Fronta je prázdná.").foregroundStyle(Color.snMuted) }
    }
    .navigationDestination(item: $picking) { pick in
      SessionPicker { ref, title in
        // Mezitím se mohl připojit jiný Mac; relace z jeho knihovny by na původní nedošla.
        guard model.connectedMac?.macID == pick.macID else { return }
        model.retarget(pick.batchID, macID: pick.macID, target: ref, title: title)
      }
    }
    .confirmationDialog("Dávka možná už je na původním Macu", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), titleVisibility: .visible, presenting: confirming) { pick in
      Button("Přesto poslat sem") { picking = pick; confirming = nil }
      Button("Zrušit", role: .cancel) { confirming = nil }
    } message: { _ in
      Text("Přenos na původní Mac skončil bez odpovědi. Pokud ji Mac přijal, čeká tam na kontrolu a tady by vznikla druhá kopie.")
    }
    .navigationTitle("Odesílání")
    .toolbar { Button("Vyčistit hotové") { model.clearDelivered() } }
    .refreshable { await model.flushQueue() }
  }

  /// Chyby, které spraví nový pokus se stejným cílem.
  func retryable(_ b: QueuedBatch) -> Bool {
    switch b.result?.failure {
    case .unknownSession, .noAccess: return false
    default: return true
    }
  }

  func describe(_ b: QueuedBatch) -> String {
    switch b.status {
    case .waiting: return model.activeMac?.macID == b.macID ? String(localized: "Čeká, až bude Mac nablízku a appka otevřená.") : String(localized: "Pro jiný Mac, ten teď není připojený.")
    case .sending: return String(localized: "Odesílá se…")
    case .failed:
      switch b.result?.failure {
      case .unknownSession: return String(localized: "Mac relaci nezná. Vyber jinou.")
      case .noAccess: return String(localized: "K relaci už nemáš přístup. Vyber jinou.")
      case .diskFull: return String(localized: "Na Macu dochází místo. Uvolni ho a zkus to znovu.")
      case .checksumMismatch: return String(localized: "Přenos se poškodil. Zkus to znovu.")
      default: return String(localized: "Nepodařilo se doručit.")
      }
    case .delivered:
      guard let r = b.result else { return String(localized: "Doručeno.") }
      var parts = [String(localized: "Doručeno \(r.delivered)")]
      if r.notices.contains(.sessionWasTrashed) { parts.append(String(localized: "relace byla v koši, Mac založil novou")) }
      if r.notices.contains(.folderMissing) { parts.append(String(localized: "složka chybí, relace je v kořeni")) }
      if r.skippedDuplicates > 0 { parts.append(String(localized: "\(r.skippedDuplicates) už na Macu bylo")) }
      if r.notices.contains(.itemsMissingOnPhone) { parts.append(String(localized: "některé položky už ve Fotkách nejsou")) }
      return parts.joined(separator: ", ") + "."
    }
  }
}
