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
        if model.activeMac == nil, !model.demo {
          NavigationLink {
            FindMacView()
          } label: {
            MacStatusCard()
          }.buttonStyle(.plain)
        } else {
          MacStatusCard()
        }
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
  @State private var seriesID = UUID()
  @State private var shots = 0
  /// Náhledy posledních snímků série, nejnovější poslední.
  @State private var thumbs: [UIImage] = []
  /// Stejné náhledy jako data, ukládají se se sérií.
  @State private var thumbData: [Data] = []
  @State private var cooling = false
  @State private var message: String?
  @State private var finished = false
  /// Dokončit se odesílá; spoušť i Dokončit čekají.
  @State private var finishing = false
  /// Cíl na Macu zmizel; relaci jde změnit i uprostřed série.
  @State private var targetLost = false
  @State private var target: SessionRef?
  @State private var targetTitle = ""

  @State private var picking = false
  /// Displej, na kterém se vybírá výřez.
  @State private var regionDisplay: DisplayInfo?
  var canShoot: Bool { !cooling && !finishing && displayID != nil && target != nil }
  @State private var askSeries = false
  /// Relace převzatá z Macu; po jejím zavření se cíl vrátí na novou relaci.
  @State private var followedOpenID: String?
  /// Relace otevřená na Macu; dokud je otevřená, fotí se do ní a cíl nejde změnit.
  var openOnMac: SessionInfo? { model.library.sessions.first(where: \.isOpenOnMac) }
  var lockedToOpen: Bool { openOnMac.map { $0.id.lowercased() == target?.id.lowercased() } ?? false }

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Card {
        HStack {
          Image(systemName: "folder").foregroundStyle(Color.snAccent)
          VStack(alignment: .leading) {
            Text(lockedToOpen ? "Do relace otevřené na Macu" : "Do relace").font(.caption).foregroundStyle(
              Color.snMuted)
            (targetTitle.isEmpty ? Text("Vyber relaci") : Text(verbatim: targetTitle)).font(.headline)
          }
          Spacer()
          if !lockedToOpen {
            // Rozfocená série patří jedné relaci; před změnou ji jde dokončit, nebo zahodit.
            Button("Změnit") { if shots > 0 && !targetLost { askSeries = true } else { picking = true } }
              .disabled(cooling || finishing)
          }
        }
      }
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
        ForEach(model.displays) { d in
          Button {
            displayID = d.id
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
                displayID == d.id ? Color.snPrimary : Color.snBorder, lineWidth: 2))
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(displayID == d.id ? .isSelected : [])
        }
      }
      Spacer()
      // Klepnutí fotí celý displej, dlouhý stisk otevře výběr výřezu.
      Image(systemName: "viewfinder").font(.system(size: 44)).foregroundStyle(.white)
        .frame(width: 132, height: 132).background(Color.snPrimary, in: Circle())
        .overlay(Circle().stroke(Color.snHeroCTA, lineWidth: 6))
        .contentShape(Circle())
        .onTapGesture { shoot() }
        .onLongPressGesture(minimumDuration: 0.45) { pickRegion() }
        .allowsHitTesting(canShoot)
        .opacity(cooling || !canShoot ? 0.55 : 1)
        .frame(maxWidth: .infinity)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Vyfotit vybraný displej")
        .accessibilityAction { shoot() }
        .accessibilityAction(named: "Vyfotit výřez") { pickRegion() }
      Text("Podrž pro výřez").font(.caption).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity)
      if let message {
        Text(message).font(.footnote).foregroundStyle(Color.snMuted).multilineTextAlignment(.center).frame(
          maxWidth: .infinity)
      }
      Spacer()
      if shots > 0 {
        HStack(spacing: 10) {
          HStack(spacing: -14) {
            ForEach(Array(thumbs.enumerated()), id: \.offset) { _, image in
              ShotThumbnail(image: image)
            }
          }
          Text("\(shots) snímků, na Macu zatím skryté")
            .font(.subheadline).foregroundStyle(Color.snMuted)
            .padding(.leading, thumbs.isEmpty ? 0 : 14)
        }
        .accessibilityElement(children: .combine)
      }
      if finished {
        Text("Série čeká na Macu na kontrolu a uložení.").font(.subheadline).foregroundStyle(Color.snSuccess).frame(
          maxWidth: .infinity)
      }
      Button("Dokončit a ukázat na Macu") { finish() }
        .buttonStyle(PrimaryButton(fill: shots > 0 ? .snHero : .snSecondary, text: shots > 0 ? .white : .snMuted))
        // Snímek v letu patří do téhle série; Dokončit počká na něj.
        .disabled(shots == 0 || cooling || finishing)
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("Vyfotit Mac")
    .fullScreenCover(item: $regionDisplay) { display in
      RegionPicker(display: display) { region in shoot(region: region, on: display.id) }
    }
    .navigationDestination(isPresented: $picking) {
      SessionPicker(selected: target) { ref, title in
        target = ref; targetTitle = title; resetSeries()
        finished = false; targetLost = false; message = nil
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
      Text("Série má \(shots) snímků v relaci \(targetTitle). Dokonči ji, nebo ji zahoď a vyber jinou relaci.")
    }
    .toolbar {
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
    // Displej připojený později se objeví; seznam se obnovuje, dokud je obrazovka otevřená.
    .task {
      while !Task.isCancelled {
        // Mac kvůli náhledům fotí každý displej; během snímku se neobnovuje.
        if !cooling && !finishing { await model.refreshDisplays() }
        try? await Task.sleep(nanoseconds: 30_000_000_000)
      }
    }
    // Otevřená relace na Macu se mění často; knihovna se obnovuje po pár sekundách.
    .task {
      while !Task.isCancelled {
        if !cooling && !finishing { await model.refreshLibraryOnly() }
        try? await Task.sleep(nanoseconds: 4_000_000_000)
      }
    }
    .onChange(of: model.library) { _, _ in followOpenSession() }
    .onChange(of: model.displays) { _, displays in
      // Prázdný seznam při výpadku spojení výběr nemaže.
      guard !displays.isEmpty else { return }
      if displayID == nil || !displays.contains(where: { $0.id == displayID }) { displayID = displays.first?.id }
    }
    .onAppear {
      displayID = displayID ?? model.displays.first?.id
      // Série rozpracovaná před ukončením appky pokračuje.
      if shots == 0, !model.demo, let saved = RemoteSeriesState.load(macID: model.activeMacID) {
        seriesID = saved.seriesID; target = saved.target; targetTitle = saved.title; shots = saved.shots
        thumbData = saved.thumbs;
        thumbs = saved.thumbs.compactMap { LinkThumbnail.image($0).map(UIImage.init(cgImage:)) }
      }
      followOpenSession()
      // Bez otevřené relace na Macu je výchozí nová relace.
      if target == nil { target = .newSession(); targetTitle = String(localized: "Nová relace") }
    }
  }

  /// Otevřená relace na Macu je cíl, dokud je otevřená; rozfocená série si svůj cíl nechá.
  func followOpenSession() {
    guard shots == 0 || targetLost else { return }
    if let open = openOnMac {
      if target?.id.lowercased() != open.id.lowercased() || targetTitle != open.title {
        target = .existing(id: open.id); targetTitle = open.title
        if targetLost { targetLost = false; resetSeries() }
      }
      followedOpenID = open.id.lowercased()
    } else if let followed = followedOpenID {
      followedOpenID = nil
      // Relace se na Macu zavřela: výchozí je zase nová relace.
      if target?.id.lowercased() == followed { target = .newSession(); targetTitle = String(localized: "Nová relace") }
    }
  }

  func pickRegion() {
    guard canShoot, let display = model.displays.first(where: { $0.id == displayID }) else { return }
    regionDisplay = display
  }

  /// `on`: displej, na kterém se výřez kreslil; výběr displeje se mezitím mohl změnit.
  func shoot(region: CaptureRegion? = nil, on regionDisplayID: UInt32? = nil) {
    guard canShoot, let displayID = regionDisplayID ?? displayID, let target else { return }
    // Série a cíl platí od stisku; výběr během odpočtu je nezmění.
    let series = seriesID
    cooling = true
    finished = false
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
          displayID: displayID, seriesID: series, target: target, index: shots, region: region)
        // Mezitím jiná relace: odpověď patří staré sérii.
        if let result, series == seriesID {
          if let failure = result.failure {
            message = failure.message
            // Odpojený displej: výběr přejde na displej, který Mac pořád má.
            if failure == .displayGone, !model.displays.contains(where: { $0.id == displayID }) {
              self.displayID = model.displays.first?.id
            }
            if failure == .targetUnavailable { targetLost = true }
          } else {
            // Pořadí drží Mac; iPhone ho jen ukazuje.
            shots = max(shots + 1, result.indexInSeries)
            // Dekóduje se jednou, ne při každém vykreslení.
            if let data = result.thumbnail, let image = LinkThumbnail.image(data).map({ UIImage(cgImage: $0) }) {
              thumbs = Array((thumbs + [image]).suffix(4)); thumbData = Array((thumbData + [data]).suffix(4))
            }
            // Starší Mac výřez nezná a vyfotí celý displej.
            message =
              region != nil && result.region == nil && !model.demo
              ? String(localized: "Mac vyfotil celou obrazovku. Výřez umí novější Screenshot Note na Macu.") : nil
            finished = false
            saveSeries()
          }
        }
      } catch {
        message = String(localized: "Mac neodpověděl. Zkontroluj, že je zapnutý a ve stejné síti.")
      }
      await cooldown
      cooling = false
    }
  }

  func finish() {
    // ID se zachytí teď; Task by jinak přečetl už nové ID série.
    let done = seriesID
    message = nil
    finishing = true
    Task {
      defer { finishing = false }
      if await model.finishSeries(done) {
        // Mezitím vybraná jiná relace už má vlastní sérii.
        guard seriesID == done else { return }
        resetSeries(); finished = true
        // Mac sérii otevře v okně; další snímky půjdou do ní.
        await model.refreshLibraryOnly()
      } else {
        // Série zůstává; Dokončit jde zkusit znovu.
        message = String(localized: "Mac Dokončit nepřevzal. Zkontroluj spojení a zkus to znovu.")
      }
    }
  }

  func resetSeries() {
    seriesID = UUID(); shots = 0; thumbs = []; thumbData = []
    // Ukázka nesmaže skutečnou rozpracovanou sérii.
    if !model.demo { FileStore.save(Optional<RemoteSeriesState>.none, as: RemoteSeriesState.file) }
  }

  func saveSeries() {
    guard !model.demo, let target, let macID = model.activeMacID else { return }
    FileStore.save(
      RemoteSeriesState(
        seriesID: seriesID, macID: macID, target: target, title: targetTitle, shots: shots, thumbs: thumbData,
        updatedAt: Date()), as: RemoteSeriesState.file, protection: .completeFileProtection)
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
