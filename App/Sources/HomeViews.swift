import ScreenshotNoteLink
import SwiftUI

struct HomeView: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 20) {
        MacStatusCard()
        if let recording = model.recording {
          NavigationLink { RecordingView() } label: {
            Label("Nahrávání do \(recording.targetTitle) běží", systemImage: "record.circle")
              .font(.headline).foregroundStyle(.white)
              .frame(maxWidth: .infinity, minHeight: 54).background(Color.snHero, in: RoundedRectangle(cornerRadius: 14))
          }
        }
        NavigationLink { RemoteView() } label: {
          ActionCard(symbol: "viewfinder", title: "Vyfotit obrazovku Macu",
                     text: model.isConnected ? "Vyber displej a zmáčkni spoušť. Snímek pořídí Mac." : "Spoušť potřebuje připojený Mac.",
                     prominent: model.isConnected)
        }
        .disabled(!model.isConnected)
        NavigationLink { RecordSetupView() } label: {
          ActionCard(symbol: "iphone.radiowaves.left.and.right", title: "Nahrávat do relace",
                     text: "Zapni nahrávání, testuj svou appku a na konci pošli screenshoty i záznamy do jedné relace.", prominent: false)
        }
        .disabled(model.recording != nil || (model.activeMac == nil && !model.demo))
        QueueSummary()
      }
      .padding(.top, 8)
    }
    .screen()
    .navigationTitle("Screenshot Note")
    .toolbar {
      NavigationLink { SettingsView() } label: { Image(systemName: "gearshape") }
        .accessibilityLabel("Nastavení")
    }
    .refreshable { await model.connectIfPossible(); await model.refreshLibrary() }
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
          Text(model.demo ? DemoData.mac.macName : model.activeMac?.macName ?? "Žádný Mac").font(.headline)
          Text(status).font(.footnote).foregroundStyle(color)
        }
        Spacer()
        if !model.demo, case .unavailable = model.connection {
          Button("Zkusit znovu") { Task { await model.retryConnect() } }.font(.subheadline.weight(.semibold))
        }
      }
    }
  }

  var status: String {
    if model.demo { return "Ukázka, nic se neposílá" }
    switch model.connection {
    case .noMac: return "Spáruj Mac v Nastavení"
    case .searching: return "Hledám v okolí…"
    case .connecting: return "Připojuji…"
    case .connected: return "Připojeno, přímé spojení"
    case .unavailable(let reason): return reason
    }
  }

  var color: Color {
    model.isConnected ? .snSuccess : (model.connection == .searching || model.connection == .connecting ? .snMuted : .snWarning)
  }
}

struct ActionCard: View {
  var symbol: String
  var title: String
  var text: String
  var prominent: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Image(systemName: symbol).font(.system(size: 32)).foregroundStyle(prominent ? Color.white : Color.snAccent)
      Spacer(minLength: 24)
      Text(title).font(.system(size: 22, weight: .bold)).multilineTextAlignment(.leading)
      Text(text).font(.system(size: 15)).multilineTextAlignment(.leading).opacity(prominent ? 0.85 : 1)
        .foregroundStyle(prominent ? Color.white : Color.snMuted)
    }
    .padding(24)
    .frame(maxWidth: .infinity, minHeight: 170, alignment: .leading)
    .foregroundStyle(prominent ? Color.white : Color.snText)
    .background(prominent ? Color.snPrimary : Color.snSurface, in: RoundedRectangle(cornerRadius: 20))
    .overlay(RoundedRectangle(cornerRadius: 20).stroke(prominent ? Color.clear : Color.snBorder))
  }
}

struct QueueSummary: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    let waiting = model.queue.filter { $0.status != .delivered }
    NavigationLink { QueueView() } label: {
      Label(waiting.isEmpty ? "Fronta je prázdná. Vše je odeslané do Macu." : "Ve frontě čeká \(waiting.reduce(0) { $0 + $1.assetIDs.count }) položek z \(waiting.count) nahrávání",
            systemImage: waiting.isEmpty ? "checkmark.circle" : "clock")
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
  @State private var thumbs: [Data] = []
  @State private var cooling = false
  @State private var message: String?
  @State private var finished = false
  @State private var target: SessionRef?
  @State private var targetTitle = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Card {
        HStack {
          Image(systemName: "folder").foregroundStyle(Color.snAccent)
          VStack(alignment: .leading) {
            Text("Do relace").font(.caption).foregroundStyle(Color.snMuted)
            Text(targetTitle.isEmpty ? "Vyber relaci" : targetTitle).font(.headline)
          }
          Spacer()
          NavigationLink("Změnit") {
            SessionPicker { ref, title in target = ref; targetTitle = title; seriesID = UUID(); shots = 0; thumbs = [] }
          }
          .disabled(shots > 0)
        }
      }
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
        ForEach(model.displays) { d in
          Button { displayID = d.id } label: {
            VStack(alignment: .leading, spacing: 4) {
              DisplayPreview(data: d.thumbnail)
              Text(d.name).font(.subheadline.weight(.semibold)).lineLimit(1)
              Text("\(d.width) × \(d.height)").font(.caption).foregroundStyle(Color.snMuted)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.snSurface, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(displayID == d.id ? Color.snPrimary : Color.snBorder, lineWidth: 2))
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(displayID == d.id ? .isSelected : [])
        }
      }
      Spacer()
      Button(action: shoot) {
        Image(systemName: "viewfinder").font(.system(size: 44)).foregroundStyle(.white)
          .frame(width: 132, height: 132).background(Color.snPrimary, in: Circle())
          .overlay(Circle().stroke(Color.snHeroCTA, lineWidth: 6))
      }
      .disabled(cooling || displayID == nil || target == nil)
      .opacity(cooling ? 0.55 : 1)
      .frame(maxWidth: .infinity)
      .accessibilityLabel("Vyfotit vybraný displej")
      if let message {
        Text(message).font(.footnote).foregroundStyle(Color.snMuted).multilineTextAlignment(.center).frame(maxWidth: .infinity)
      }
      Spacer()
      if shots > 0 {
        HStack(spacing: 10) {
          HStack(spacing: -14) {
            ForEach(Array(thumbs.suffix(4).enumerated()), id: \.offset) { _, data in
              ShotThumbnail(data: data)
            }
          }
          Text("\(shots) \(shots == 1 ? "snímek" : shots < 5 ? "snímky" : "snímků"), na Macu zatím skryté")
            .font(.subheadline).foregroundStyle(Color.snMuted)
            .padding(.leading, thumbs.isEmpty ? 0 : 14)
        }
        .accessibilityElement(children: .combine)
      }
      if finished {
        Text("Relace je otevřená na Macu.").font(.subheadline).foregroundStyle(Color.snSuccess).frame(maxWidth: .infinity)
      }
      Button("Dokončit a ukázat na Macu") {
        // ID se zachytí teď; Task by jinak přečetl už nové ID série.
        let done = seriesID
        message = nil
        Task {
          if await model.finishSeries(done) {
            seriesID = UUID(); shots = 0; thumbs = []; finished = true
          } else {
            // Série zůstává; Dokončit jde zkusit znovu.
            message = "Mac Dokončit nepřevzal. Zkontroluj spojení a zkus to znovu."
          }
        }
      }
      .buttonStyle(PrimaryButton(fill: shots > 0 ? .snHero : .snSecondary, text: shots > 0 ? .white : .snMuted))
      .disabled(shots == 0)
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("Vyfotit Mac")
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
      .accessibilityLabel(delay == 0 ? "Časovač vypnutý" : "Časovač \(delay) sekund")
    }
    .onAppear {
      displayID = displayID ?? model.displays.first?.id
      if target == nil, let open = model.library.sessions.first(where: \.isOpenOnMac) ?? model.library.sessions.first {
        target = .existing(id: open.id)
        targetTitle = open.title
      }
    }
  }

  func shoot() {
    guard let displayID, let target else { return }
    cooling = true
    Task {
      if delay > 0 {
        message = "Fotím za \(delay) s…"
        try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000_000)
      }
      async let cooldown: Void = { try? await Task.sleep(nanoseconds: UInt64(minimumCaptureInterval * 1_000_000_000)) }()
      do {
        if let result = try await model.capture(displayID: displayID, seriesID: seriesID, target: target, index: shots) {
          if let failure = result.failure {
            message = text(for: failure)
            // Odpojený displej: výběr přejde na displej, který Mac pořád má.
            if failure == .displayGone, !model.displays.contains(where: { $0.id == displayID }) { self.displayID = model.displays.first?.id }
          } else {
            // Pořadí drží Mac; iPhone ho jen ukazuje.
            shots = max(shots + 1, result.indexInSeries)
            if let data = result.thumbnail { thumbs = Array((thumbs + [data]).suffix(4)) }
            message = nil
            finished = false
          }
        }
      } catch {
        message = "Mac neodpověděl. Zkontroluj, že je zapnutý a ve stejné síti."
      }
      await cooldown
      cooling = false
    }
  }

  func text(for failure: CaptureFailure) -> String {
    switch failure {
    case .tooSoon: return "Mac je zaneprázdněný nebo snímky šly moc rychle po sobě. Zkus to znovu."
    case .macLocked: return "Mac je zamčený nebo spí. Odemkni ho a zkus to znovu."
    case .noScreenPermission: return "Mac nemá oprávnění k nahrávání obrazovky. Povol ho v Nastavení systému › Soukromí a zabezpečení."
    case .displayGone: return "Displej se odpojil nebo změnil. Seznam displejů je obnovený."
    case .declinedOnMac: return "Snímek byl na Macu odmítnut."
    case .targetUnavailable: return "Relace na Macu není dostupná. Vyber jinou."
    case .internalError: return "Snímek se na Macu nepovedl. Zkus to znovu."
    }
  }
}

/// Náhled displeje z Macu; bez něj ikona.
struct DisplayPreview: View {
  let data: Data?
  var body: some View {
    if let data, let image = UIImage(data: data) {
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
  let data: Data
  var body: some View {
    Group {
      if let image = UIImage(data: data) { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) } else { Color.snSecondary }
    }
    .frame(width: 44, height: 30).clipped()
    .clipShape(RoundedRectangle(cornerRadius: 5))
    .overlay(RoundedRectangle(cornerRadius: 5).stroke(Color.white, lineWidth: 2))
    .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
  }
}
