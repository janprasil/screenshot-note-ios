import ScreenshotNoteLink
import SwiftUI

struct HomeView: View {
  @EnvironmentObject var model: AppModel
  /// Cesta z připomínky žije jen v této navigaci; nová navigace začne bez ní.
  @State private var route: RecordingRoute?
  /// Obrazovka pro screenshoty do App Store (-SNDemo -SNScreen …).
  @State private var shot: DemoScreen?
  @State private var shotTaken = false

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        MacStatusLink()
        RecordingBanner()
        NavigationLink {
          RemoteView()
        } label: {
          ActionCard(
            symbol: "viewfinder", title: "Vyfotit obrazovku Macu",
            text: model.isConnected
              ? "Vyber displej a zmáčkni spoušť. Snímek pořídí Mac." : "Spoušť potřebuje připojený Mac.")
        }
        .disabled(!model.isConnected)
        NavigationLink {
          RecordSetupView()
        } label: {
          ActionCard(
            symbol: "iphone.radiowaves.left.and.right", title: "Nahrát obrazovku iPhonu",
            text: "Zapni nahrávání a pořizuj screenshoty i záznamy obrazovky. Na konci je pošleš do jedné relace.")
        }
        .disabled(model.recording != nil || (model.activeMac == nil && !model.demo))
        QueueSummary()
      }
      .padding(.top, 8)
    }
    .screen()
    .navigationTitle("Screenshot Note")
    .toolbar {
      NavigationLink {
        SettingsView()
      } label: {
        Image(systemName: "gearshape")
      }
      .accessibilityLabel("Nastavení")
    }
    .refreshable {
      await model.connectIfPossible(); await model.refreshLibrary()
    }
    .navigationDestination(item: $route) { route in
      RecordingView(reviewOnAppear: route == .review)
    }
    .navigationDestination(item: $shot) { screen in
      switch screen {
      case .remote: RemoteView()
      case .record: RecordSetupView()
      case .settings: SettingsView()
      }
    }
    .onAppear {
      takeRoute(); takeShot()
    }
    .onChange(of: model.demo) { _, _ in takeShot() }
    .onChange(of: model.recordingRoute) { _, _ in takeRoute() }
  }

  /// Jen poprvé, po návratu zpět už ne.
  func takeShot() {
    guard model.demo, !shotTaken, route == nil else { return }
    shotTaken = true
    shot = DemoScreen.requested
  }

  func takeRoute() {
    guard let next = model.recordingRoute else { return }
    model.recordingRoute = nil
    route = next
  }
}

/// Without a Mac the card leads to pairing.
struct MacStatusLink: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    if model.activeMac == nil, !model.demo {
      NavigationLink {
        FindMacView()
      } label: {
        MacStatusCard()
      }.buttonStyle(.plain)
    } else {
      MacStatusCard()
    }
  }
}

/// A running or ended recording; leads to its screen.
struct RecordingBanner: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    if let recording = model.recording {
      NavigationLink {
        RecordingView()
      } label: {
        Label(
          recording.endedAt != nil
            ? "Nahrávání do \(recording.targetTitle) je ukončené, zkontroluj ho"
            : "Nahrávání do \(recording.targetTitle) běží",
          systemImage: recording.endedAt != nil ? "stop.circle" : "record.circle"
        )
        .font(.headline).foregroundStyle(.white)
        .frame(maxWidth: .infinity, minHeight: 54).background(Color.snHero, in: RoundedRectangle(cornerRadius: 14))
      }
    }
  }
}

struct MacStatusCard: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    Card {
      HStack(spacing: 12) {
        Image(systemName: "laptopcomputer").foregroundStyle(Color.snAccent)
          .frame(width: 40, height: 40).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 10))
        VStack(alignment: .leading, spacing: 2) {
          Text(model.demo ? DemoData.mac.macName : model.activeMac?.macName ?? String(localized: "Žádný Mac")).font(
            .headline)
          Text(status).font(.footnote).foregroundStyle(color)
        }
        Spacer()
        if !model.demo, model.activeMac == nil {
          Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted)
        }
        if !model.demo, case .unavailable = model.connection {
          Button("Zkusit znovu") { Task { await model.retryConnect() } }.font(.subheadline.weight(.semibold))
        }
      }
    }
  }

  var status: String {
    if model.demo { return String(localized: "Ukázka, nic se neposílá") }
    switch model.connection {
    case .noMac: return String(localized: "Klepni pro spárování")
    case .searching: return String(localized: "Hledám v okolí…")
    case .connecting: return String(localized: "Připojuji…")
    case .connected: return String(localized: "Připojeno, přímé spojení")
    case .unavailable(let reason): return reason
    }
  }

  var color: Color {
    model.isConnected
      ? .snSuccess : (model.connection == .searching || model.connection == .connecting ? .snMuted : .snWarning)
  }
}

/// Obě akce vypadají stejně; žádná není hlavní. Nedostupná je ztlumená.
struct ActionCard: View {
  @Environment(\.isEnabled) private var isEnabled
  var symbol: String
  var title: LocalizedStringKey
  var text: LocalizedStringKey

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Image(systemName: symbol).font(.system(size: 32)).foregroundStyle(Color.snAccent)
      Spacer(minLength: 24)
      Text(title).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.leading)
      Text(text).font(.system(size: 15)).multilineTextAlignment(.leading).foregroundStyle(Color.snMuted)
    }
    .padding(24)
    .frame(maxWidth: .infinity, minHeight: 170, alignment: .leading)
    .foregroundStyle(Color.snText)
    .background(Color.snSurface, in: RoundedRectangle(cornerRadius: 20))
    .overlay(RoundedRectangle(cornerRadius: 20).stroke(Color.snBorder))
    .opacity(isEnabled ? 1 : 0.55)
  }
}

struct QueueSummary: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    let waiting = model.queue.filter { $0.status != .delivered }
    NavigationLink {
      QueueView()
    } label: {
      Label(
        waiting.isEmpty
          ? "Fronta je prázdná. Vše je odeslané do Macu."
          : "Ve frontě: \(String(localized: "\(waiting.reduce(0) { $0 + $1.assetIDs.count }) položek")) z \(waiting.count) nahrávání",
        systemImage: waiting.isEmpty ? "checkmark.circle" : "clock"
      )
      .font(.subheadline).foregroundStyle(waiting.isEmpty ? Color.snMuted : Color.snWarning)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(14).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 12))
    }
  }
}

struct RemoteView: View {
  @EnvironmentObject var model: AppModel
  @State private var displayID: UInt32?
  @State private var delay = 0
  @State private var series = RemoteSeries()
  @State private var cooling = false
  @State private var message: String?
  /// Dokončit se odesílá; spoušť i Dokončit čekají.
  @State private var finishing = false
  @State private var picking = false
  /// Displej, na kterém se vybírá výřez.
  @State private var regionDisplay: DisplayInfo?
  var canShoot: Bool { !cooling && !finishing && displayID != nil && series.target != nil }
  @State private var askSeries = false
  var openOnMac: SessionInfo? { model.library.sessions.first(where: \.isOpenOnMac) }
  var lockedToOpen: Bool { series.isLocked(to: openOnMac) }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      RemoteTargetCard(title: series.title, locked: lockedToOpen, disabled: cooling || finishing) {
        if series.asksBeforeChange { askSeries = true } else { picking = true }
      }
      DisplayGrid(displays: model.displays, selection: $displayID)
      Spacer()
      Shutter(enabled: canShoot, dimmed: cooling || !canShoot, shoot: { shoot() }, pickRegion: pickRegion)
      if let message {
        Text(message).font(.footnote).foregroundStyle(Color.snMuted).multilineTextAlignment(.center).frame(
          maxWidth: .infinity)
      }
      Spacer()
      SeriesFooter(series: series, busy: cooling || finishing, finish: finish)
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("Vyfotit Mac")
    .fullScreenCover(item: $regionDisplay) { display in
      RegionPicker(display: display) { region in shoot(region: region, on: display.id) }
    }
    .navigationDestination(isPresented: $picking) {
      SessionPicker(selected: series.target) { ref, title in
        series.select(ref, title: title)
        clearSavedSeries()
        message = nil
      }
    }
    .confirmationDialog("Rozfocená série", isPresented: $askSeries, titleVisibility: .visible) {
      Button("Dokončit a ukázat na Macu") { finish() }
      Button("Zahodit sérii", role: .destructive) {
        resetSeries()
        // Otevřená relace na Macu je cíl i po zahození; výběr by ho hned přepsal zpět.
        followOpenSession()
        if !lockedToOpen { picking = true }
      }
      Button("Zrušit", role: .cancel) {}
    } message: {
      Text("Série má \(series.shots) snímků v relaci \(series.title). Dokonči ji, nebo ji zahoď a vyber jinou relaci.")
    }
    .toolbar { TimerMenu(delay: $delay) }
    .task { await refreshLoop(every: 30) { await model.refreshDisplays() } }
    .task { await refreshLoop(every: 4) { await model.refreshLibraryOnly() } }
    .onChange(of: model.library) { _, _ in followOpenSession() }
    .onChange(of: model.displays) { _, displays in
      // Prázdný seznam při výpadku spojení výběr nemaže.
      guard !displays.isEmpty else { return }
      if displayID == nil || !displays.contains(where: { $0.id == displayID }) { displayID = displays.first?.id }
    }
    .onAppear {
      displayID = displayID ?? model.displays.first?.id
      if series.shots == 0, !model.demo, let saved = RemoteSeriesState.load(macID: model.activeMacID) {
        series.restore(saved)
      }
      followOpenSession()
      series.useNewSessionIfUnset()
    }
  }

  /// Displej připojený později se objeví a otevřená relace na Macu se mění často; obnovuje se, dokud je obrazovka
  /// otevřená. Mac kvůli náhledům fotí každý displej; během snímku se neobnovuje.
  func refreshLoop(every seconds: UInt64, _ refresh: () async -> Void) async {
    while !Task.isCancelled {
      if !cooling && !finishing { await refresh() }
      try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
    }
  }

  func followOpenSession() {
    if series.follow(open: openOnMac) { clearSavedSeries() }
  }

  func pickRegion() {
    guard canShoot, let display = model.displays.first(where: { $0.id == displayID }) else { return }
    regionDisplay = display
  }

  /// `on`: displej, na kterém se výřez kreslil; výběr displeje se mezitím mohl změnit.
  func shoot(region: CaptureRegion? = nil, on regionDisplayID: UInt32? = nil) {
    guard canShoot, let displayID = regionDisplayID ?? displayID, let target = series.target else { return }
    // Série a cíl platí od stisku; výběr během odpočtu je nezmění.
    let seriesID = series.id
    cooling = true
    series.finished = false
    Task {
      if delay > 0 {
        message = String(localized: "Fotím za \(delay) s…")
        try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
      }
      async let cooldown: Void = {
        try? await Task.sleep(nanoseconds: UInt64(minimumCaptureInterval * 1_000_000_000))
      }()
      do {
        let result = try await model.capture(
          displayID: displayID, seriesID: seriesID, target: target, index: series.shots, region: region)
        if let result { show(series.apply(result, seriesID: seriesID, wantedRegion: region != nil), on: displayID) }
      } catch {
        message = String(localized: "Mac neodpověděl. Zkontroluj, že je zapnutý a ve stejné síti.")
      }
      await cooldown
      cooling = false
    }
  }

  private func show(_ outcome: RemoteSeries.ShotOutcome, on displayID: UInt32) {
    switch outcome {
    case .ignored: break
    case .failed(let failure):
      message = failure.message
      // Odpojený displej: výběr přejde na displej, který Mac pořád má.
      if failure == .displayGone, !model.displays.contains(where: { $0.id == displayID }) {
        self.displayID = model.displays.first?.id
      }
    case .added(let regionIgnored):
      message =
        regionIgnored && !model.demo
        ? String(localized: "Mac vyfotil celou obrazovku. Výřez umí novější Screenshot Note na Macu.") : nil
      saveSeries()
    }
  }

  func finish() {
    // ID se zachytí teď; Task by jinak přečetl už nové ID série.
    let done = series.id
    message = nil
    finishing = true
    Task {
      defer { finishing = false }
      if await model.finishSeries(done) {
        guard series.finish(done) else { return }
        clearSavedSeries()
        // Mac sérii otevře v okně; další snímky půjdou do ní.
        await model.refreshLibraryOnly()
      } else {
        // Série zůstává; Dokončit jde zkusit znovu.
        message = String(localized: "Mac Dokončit nepřevzal. Zkontroluj spojení a zkus to znovu.")
      }
    }
  }

  func resetSeries() {
    series.reset()
    clearSavedSeries()
  }

  /// Ukázka nesmaže skutečnou rozpracovanou sérii.
  func clearSavedSeries() {
    if !model.demo { FileStore.save(Optional<RemoteSeriesState>.none, as: RemoteSeriesState.file) }
  }

  func saveSeries() {
    guard !model.demo, let macID = model.activeMacID, let state = series.state(macID: macID) else { return }
    FileStore.save(state, as: RemoteSeriesState.file, protection: .completeFileProtection)
  }
}

/// Target of the series: the session open on the Mac, or the picked one.
struct RemoteTargetCard: View {
  let title: String
  let locked: Bool
  let disabled: Bool
  let change: () -> Void

  var body: some View {
    Card {
      HStack {
        Image(systemName: "folder").foregroundStyle(Color.snAccent)
        VStack(alignment: .leading) {
          Text(locked ? "Do relace otevřené na Macu" : "Do relace").font(.caption).foregroundStyle(Color.snMuted)
          (title.isEmpty ? Text("Vyber relaci") : Text(verbatim: title)).font(.headline)
        }
        Spacer()
        if !locked {
          Button("Změnit", action: change).disabled(disabled)
        }
      }
    }
  }
}

struct DisplayGrid: View {
  let displays: [DisplayInfo]
  @Binding var selection: UInt32?

  var body: some View {
    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
      ForEach(displays) { d in
        Button {
          selection = d.id
        } label: {
          VStack(alignment: .leading, spacing: 4) {
            DisplayPreview(data: d.thumbnail)
            Text(d.name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(d.width) × \(d.height)").font(.caption).foregroundStyle(Color.snMuted)
          }
          .padding(12).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color.snSurface, in: RoundedRectangle(cornerRadius: 14))
          .overlay(
            RoundedRectangle(cornerRadius: 14).stroke(
              selection == d.id ? Color.snPrimary : Color.snBorder, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selection == d.id ? .isSelected : [])
      }
    }
  }
}

/// A tap shoots the whole display, a long press opens the region picker.
struct Shutter: View {
  let enabled: Bool
  let dimmed: Bool
  let shoot: () -> Void
  let pickRegion: () -> Void

  var body: some View {
    Image(systemName: "viewfinder").font(.system(size: 44)).foregroundStyle(.white)
      .frame(width: 132, height: 132).background(Color.snPrimary, in: Circle())
      .overlay(Circle().stroke(Color.snHeroCTA, lineWidth: 6))
      .contentShape(Circle())
      .onTapGesture { shoot() }
      .onLongPressGesture(minimumDuration: 0.45) { pickRegion() }
      .allowsHitTesting(enabled)
      .opacity(dimmed ? 0.55 : 1)
      .frame(maxWidth: .infinity)
      .accessibilityElement()
      .accessibilityAddTraits(.isButton)
      .accessibilityLabel("Vyfotit vybraný displej")
      .accessibilityAction { shoot() }
      .accessibilityAction(named: "Vyfotit výřez") { pickRegion() }
    Text("Podrž pro výřez").font(.caption).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity)
  }
}

/// Thumbnails and shot count of the series, the state after Finish, and the Finish button.
struct SeriesFooter: View {
  let series: RemoteSeries
  let busy: Bool
  let finish: () -> Void

  var body: some View {
    if series.shots > 0 {
      HStack(spacing: 10) {
        HStack(spacing: -14) {
          ForEach(Array(series.thumbs.enumerated()), id: \.offset) { _, thumb in
            ShotThumbnail(image: thumb.image)
          }
        }
        Text("\(series.shots) snímků, na Macu zatím skryté")
          .font(.subheadline).foregroundStyle(Color.snMuted)
          .padding(.leading, series.thumbs.isEmpty ? 0 : 14)
      }
      .accessibilityElement(children: .combine)
    }
    if series.finished {
      Text("Série čeká na Macu na kontrolu a uložení.").font(.subheadline).foregroundStyle(Color.snSuccess).frame(
        maxWidth: .infinity)
    }
    Button("Dokončit a ukázat na Macu", action: finish)
      .buttonStyle(
        PrimaryButton(fill: series.shots > 0 ? .snHero : .snSecondary, text: series.shots > 0 ? .white : .snMuted)
      )
      // Snímek v letu patří do téhle série; Dokončit počká na něj.
      .disabled(series.shots == 0 || busy)
  }
}

struct TimerMenu: View {
  @Binding var delay: Int

  var body: some View {
    Menu {
      Picker("Časovač", selection: $delay) {
        Text("Ihned").tag(0)
        Text("Za 3 sekundy").tag(3)
        Text("Za 5 sekund").tag(5)
      }
    } label: {
      Label(delay == 0 ? "Časovač" : "\(delay) s", systemImage: "timer")
        .labelStyle(.titleAndIcon)
    }
    .accessibilityLabel(delay == 0 ? Text("Časovač vypnutý") : Text("Časovač \(delay) sekund"))
  }
}

/// Náhled displeje z Macu; bez něj ikona.
struct DisplayPreview: View {
  let data: Data?
  /// Dekódované náhledy; seznam displejů se vykresluje často.
  private static let cache = NSCache<NSData, UIImage>()
  private var image: UIImage? {
    guard let data else { return nil }
    if let hit = Self.cache.object(forKey: data as NSData) { return hit }
    guard let decoded = LinkThumbnail.image(data).map({ UIImage(cgImage: $0) }) else { return nil }
    Self.cache.setObject(decoded, forKey: data as NSData)
    return decoded
  }
  var body: some View {
    if let image {
      Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
        .frame(height: 56).frame(maxWidth: .infinity).clipped()
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .accessibilityHidden(true)
    } else {
      Image(systemName: "display").font(.title2).frame(height: 56)
    }
  }
}

/// Malý náhled pořízeného snímku pod spouští.
struct ShotThumbnail: View {
  let image: UIImage
  var body: some View {
    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
      .frame(width: 44, height: 30).clipped()
      .clipShape(RoundedRectangle(cornerRadius: 5))
      .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 2))
      .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
      .accessibilityHidden(true)
  }
}
