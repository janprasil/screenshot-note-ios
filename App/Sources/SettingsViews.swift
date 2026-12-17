import ActivityKit
import ScreenshotNoteLink
import SwiftUI

/// Odkazy na web Screenshot Note.
enum WebLinks {
  static let site = URL(string: "https://screenshotnote.com")!
  /// Právní dokumenty jsou česky a anglicky; ostatní jazyky dostanou angličtinu.
  static var language: String { Locale.preferredLanguages.first?.hasPrefix("cs") == true ? "cs" : "en" }
  static var privacy: URL { legal("apps_privacy") }
  static var terms: URL { legal("apps_license") }
  static let help = site.appending(path: "help")
  static let macDownload = site.appending(path: "download")
  static let sourceLicense = URL(string: "https://github.com/janprasil/screenshot-note-ios/blob/main/LICENSE")!

  private static func legal(_ type: String) -> URL {
    site.appending(path: "legal/\(type)").appending(queryItems: [URLQueryItem(name: "lang", value: language)])
  }
}

struct MacsSection: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    Section {
      // Ukázka má jen svůj Mac, bez detailu a odebrání.
      if model.demo {
        HStack {
          Text(DemoData.mac.macName)
          Spacer()
          Text("Ukázka, nic se neposílá").font(.subheadline).foregroundStyle(Color.snSuccess)
        }
      }
      ForEach(model.pairedMacs) { mac in
        NavigationLink {
          MacDetailView(macID: mac.macID)
        } label: {
          HStack {
            Text(mac.macName)
            Spacer()
            MacStatusText(mac: mac)
          }
        }
      }
      NavigationLink {
        FindMacView()
      } label: {
        Text("Přidat Mac").fontWeight(.semibold).foregroundStyle(Color.snAccent)
      }
    } header: {
      Text("Macy")
    } footer: {
      if model.pairedMacs.isEmpty && !model.demo { Text("Zatím žádný spárovaný Mac.") }
    }
  }
}

struct AboutSection: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    Section("O aplikaci") {
      // Během nahrávání by se ukázka smíchala se skutečným nahráváním.
      if model.demo {
        Button {
          model.exitDemo()
        } label: {
          SettingsRow(title: "Ukončit ukázku", symbol: nil)
        }
      } else if model.recording == nil {
        Button {
          model.enterDemo()
        } label: {
          SettingsRow(title: "Vyzkoušet ukázku", symbol: nil)
        }
      }
      Link(destination: WebLinks.privacy) { SettingsRow(title: "Ochrana osobních údajů", symbol: "arrow.up.right") }
      Link(destination: WebLinks.terms) { SettingsRow(title: "Podmínky použití", symbol: "arrow.up.right") }
      Link(destination: WebLinks.sourceLicense) {
        SettingsRow(title: "Licence open source", symbol: "arrow.up.right")
      }
      Link(destination: WebLinks.help) { SettingsRow(title: "Podpora a zpětná vazba", symbol: "arrow.up.right") }
    }
  }
}

struct SettingsView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.scenePhase) private var scenePhase
  @State private var activitiesEnabled = true

  var body: some View {
    List {
      MacsSection()
      Section {
        Toggle("Live Activity při nahrávání", isOn: $model.liveActivityEnabled)
        Toggle("Název relace na zamčené obrazovce", isOn: $model.lockScreenTitle)
      } header: {
        Text("Chování")
      } footer: {
        if activitiesEnabled {
          Text(
            "Na zamčené obrazovce a v Dynamic Islandu ukáže běžící nahrávání s tlačítkem Ukončit. Název relace se tam a v připomínce ukáže, jen když ho zapneš."
          )
        } else {
          Text("Živé aktivity jsou pro Screenshot Note vypnuté v Nastavení iOS.")
        }
      }
      Section {
        ShareLink(item: WebLinks.macDownload) {
          SettingsRow(title: "Stáhnout appku pro Mac", symbol: "square.and.arrow.up")
        }
      } footer: {
        Text("Pošli si odkaz do Macu, třeba přes AirDrop. Appka pro Mac je zdarma.")
      }
      AboutSection()
      Section {
        Text("Screenshot Note pro iPhone \(Self.version)")
          .font(.footnote).foregroundStyle(Color.snMuted)
          .frame(maxWidth: .infinity)
          .listRowBackground(Color.clear)
      }
    }
    .navigationTitle("Nastavení")
    // Přepínač v Nastavení iOS se mohl mezitím změnit.
    .onChange(of: scenePhase, initial: true) { _, _ in
      activitiesEnabled = ActivityAuthorizationInfo().areActivitiesEnabled
    }
  }

  static var version: String {
    let info = Bundle.main.infoDictionary
    let short = info?["CFBundleShortVersionString"] as? String ?? ""
    let build = info?["CFBundleVersion"] as? String ?? ""
    return build.isEmpty ? short : "\(short) (\(build))"
  }
}

/// Řádek s textem a malou ikonou vpravo.
struct SettingsRow: View {
  var title: LocalizedStringKey
  var symbol: String?

  var body: some View {
    HStack {
      Text(title).foregroundStyle(Color.snText)
      Spacer()
      if let symbol {
        Image(systemName: symbol).font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted).accessibilityHidden(
          true)
      }
    }
  }
}

/// Stav Macu v seznamu: připojený, nablízku, nebo mimo dosah.
struct MacStatusText: View {
  @EnvironmentObject var model: AppModel
  let mac: PairedMac

  var body: some View {
    let (text, color) = status
    Text(text).font(.subheadline).foregroundStyle(color)
  }

  var status: (LocalizedStringKey, Color) {
    // U vybraného Macu rozhoduje stav spojení; nalezený Mac může spojení odmítnout.
    if mac.macID == model.activeMacID {
      switch model.connection {
      case .connected: return ("Připojeno", .snSuccess)
      case .connecting: return ("Připojuji…", .snMuted)
      case .unavailable where isNearby: return ("Nedostupný", .snWarning)
      default: break
      }
    }
    return (isNearby ? "Nablízku" : "Mimo dosah", .snMuted)
  }

  var isNearby: Bool { model.discovered.contains { $0.macID == mac.macID } }
}

struct MacInfoSection: View {
  @EnvironmentObject var model: AppModel
  let mac: PairedMac
  let waiting: Int

  var body: some View {
    Section {
      LabeledContent("Název", value: mac.macName)
      LabeledContent("Stav") { MacStatusText(mac: mac) }
      if mac.macID == model.activeMacID, case .unavailable(let reason) = model.connection,
        model.discovered.contains(where: { $0.macID == mac.macID })
      {
        Text(reason).font(.footnote).foregroundStyle(Color.snMuted)
      }
      if waiting > 0 {
        LabeledContent("Dávky ve frontě", value: "\(waiting)")
      }
    }
  }
}

struct MacDetailView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  let macID: UUID
  @State private var confirmForget = false

  var body: some View {
    List {
      if let mac {
        MacInfoSection(mac: mac, waiting: waiting)
        Section {
          if model.activeMacID == mac.macID {
            Label("Tento Mac se používá", systemImage: "checkmark").foregroundStyle(Color.snMuted)
          } else {
            Button("Používat tento Mac") {
              model.activeMacID = mac.macID
              dismiss()
            }
          }
        }
        Section {
          Button("Odebrat Mac", role: .destructive) { confirmForget = true }
        } footer: {
          Text("Na Macu odeber i tento iPhone v okně iPhony, ať se nemůže znovu připojit.")
        }
      }
    }
    .navigationTitle(mac?.macName ?? "Mac")
    .confirmationDialog("Odebrat \(mac?.macName ?? "Mac")?", isPresented: $confirmForget, titleVisibility: .visible) {
      Button("Odebrat", role: .destructive) {
        if let mac { model.forget(mac) }
        dismiss()
      }
      if lastMac, pending > 0 {
        Button("Odebrat a smazat frontu", role: .destructive) {
          if let mac { model.forget(mac, clearQueue: true) }
          dismiss()
        }
      }
      Button("Zrušit", role: .cancel) {}
    } message: {
      forgetMessage
    }
  }

  @ViewBuilder var forgetMessage: some View {
    if lastMac, pending > 0 || recordingHere {
      Text(
        "iPhone zapomene klíč k tomuto Macu. Dávky ve frontě zůstanou a odejdou, až tento Mac znovu spáruješ. Frontu můžeš i smazat."
      )
    } else if waiting > 0 || recordingHere {
      Text(
        "iPhone zapomene klíč k tomuto Macu. Dávky ve frontě i z běžícího nahrávání zůstanou a půjde je poslat do jiného Macu."
      )
    } else {
      Text("iPhone zapomene klíč k tomuto Macu. Pro další spojení bude potřeba nové párování.")
    }
  }

  var mac: PairedMac? { model.pairedMacs.first { $0.macID == macID } }
  var recordingHere: Bool { model.recording?.macID == macID }
  var waiting: Int { model.queue.filter { $0.macID == macID && $0.status != .delivered }.count }
  var lastMac: Bool { model.pairedMacs.count == 1 }
  /// Nedoručené dávky, které jde smazat (ne ty, co se právě posílají).
  var pending: Int { model.queue.filter { $0.status != .delivered && $0.status != .sending }.count }
}
