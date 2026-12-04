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
          Button("Zkusit znovu") { Task { await model.connectIfPossible() } }.font(.subheadline.weight(.semibold))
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
  @State private var cooling = false
  @State private var message: String?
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
            SessionPicker { ref, title in target = ref; targetTitle = title; seriesID = UUID(); shots = 0 }
          }
          .disabled(shots > 0)
        }
      }
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
        ForEach(model.displays) { d in
          Button { displayID = d.id } label: {
            VStack(alignment: .leading, spacing: 4) {
              Image(systemName: "display").font(.title2)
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
      if let message { Text(message).font(.footnote).foregroundStyle(Color.snMuted).frame(maxWidth: .infinity) }
      Spacer()
      if shots > 0 {
        Text("\(shots) \(shots == 1 ? "snímek" : shots < 5 ? "snímky" : "snímků"), na Macu zatím skryté")
          .font(.subheadline).foregroundStyle(Color.snMuted)
      }
      Button("Dokončit a ukázat na Macu") {
        // ID se zachytí teď; Task by jinak přečetl už nové ID série.
        let finished = seriesID
        Task { await model.finishSeries(finished) }
        seriesID = UUID()
        shots = 0
        message = "Relace je otevřená na Macu."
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
      let result = await model.capture(displayID: displayID, seriesID: seriesID, target: target)
      if let result {
        if let failure = result.failure {
          message = text(for: failure)
        } else {
          shots += 1
          message = nil
        }
      }
      await cooldown
      cooling = false
    }
  }

  func text(for failure: CaptureFailure) -> String {
    switch failure {
    case .tooSoon: return "Moc rychle po sobě."
    case .macLocked: return "Mac je zamčený."
    case .noScreenPermission: return "Mac nemá oprávnění k nahrávání obrazovky."
    case .displayGone: return "Displej se odpojil."
    case .declinedOnMac: return "Snímek na Macu odmítnut."
    case .targetUnavailable: return "Relace není dostupná, vyber jinou."
    case .internalError: return "Snímek se nepovedl."
    }
  }
}
