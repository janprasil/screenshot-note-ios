import ActivityKit
import ScreenshotNoteLink
import SwiftUI

/// Links to the Screenshot Note website.
enum WebLinks {
  static let site = URL(string: "https://screenshotnote.com")!
  /// Legal documents are in Czech and English; other languages get English.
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
      // The demo has only its own Mac, without detail and removal.
      if model.demo {
        HStack {
          Text(DemoData.mac.macName)
          Spacer()
          Text("common.demoNothingSent").font(.subheadline).foregroundStyle(Color.snSuccess)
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
        Text("settings.addMac").fontWeight(.semibold).foregroundStyle(Color.snAccent)
      }
    } header: {
      Text("settings.macs")
    } footer: {
      if model.pairedMacs.isEmpty && !model.demo { Text("settings.noPairedMacYet") }
    }
  }
}

struct AboutSection: View {
  @EnvironmentObject var model: AppModel

  var body: some View {
    Section("settings.about") {
      // During a recording the demo would mix with the real recording.
      if model.demo {
        Button {
          model.exitDemo()
        } label: {
          SettingsRow(title: "settings.endDemo", symbol: nil)
        }
      } else if model.recording == nil {
        Button {
          model.enterDemo()
        } label: {
          SettingsRow(title: "settings.tryDemo", symbol: nil)
        }
      }
      Link(destination: WebLinks.privacy) { SettingsRow(title: "settings.privacyPolicy", symbol: "arrow.up.right") }
      Link(destination: WebLinks.terms) { SettingsRow(title: "settings.termsUse", symbol: "arrow.up.right") }
      Link(destination: WebLinks.sourceLicense) {
        SettingsRow(title: "settings.openSourceLicense", symbol: "arrow.up.right")
      }
      Link(destination: WebLinks.help) { SettingsRow(title: "settings.supportFeedback", symbol: "arrow.up.right") }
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
        Toggle("settings.liveActivityWhileRecording", isOn: $model.liveActivityEnabled)
        Toggle("settings.sessionNameLockScreen", isOn: $model.lockScreenTitle)
      } header: {
        Text("settings.behavior")
      } footer: {
        if activitiesEnabled {
          Text(
            "settings.showsRunningRecordingStop"
          )
        } else {
          Text("settings.liveActivitiesTurnedOff")
        }
      }
      Section {
        ShareLink(item: WebLinks.macDownload) {
          SettingsRow(title: "settings.getMacApp", symbol: "square.and.arrow.up")
        }
      } footer: {
        Text("settings.sendLinkMacExample")
      }
      AboutSection()
      Section {
        Text("settings.screenshotNoteIPhone \(Self.version)")
          .font(.footnote).foregroundStyle(Color.snMuted)
          .frame(maxWidth: .infinity)
          .listRowBackground(Color.clear)
      }
    }
    .navigationTitle("settings.title")
    // The toggle in iOS Settings may have changed meanwhile.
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

/// Row with text and a small icon on the right.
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

/// Mac status in the list: connected, nearby or out of range.
struct MacStatusText: View {
  @EnvironmentObject var model: AppModel
  let mac: PairedMac

  var body: some View {
    let (text, color) = status
    Text(text).font(.subheadline).foregroundStyle(color)
  }

  var status: (LocalizedStringKey, Color) {
    // For the selected Mac the connection state decides; a Mac that was found can refuse the connection.
    if mac.macID == model.activeMacID {
      switch model.connection {
      case .connected: return ("settings.mac.connected", .snSuccess)
      case .connecting: return ("common.connecting", .snMuted)
      case .unavailable where isNearby: return ("settings.mac.unavailable", .snWarning)
      default: break
      }
    }
    return (isNearby ? "settings.mac.nearby" : "common.outRange", .snMuted)
  }

  var isNearby: Bool { model.discovered.contains { $0.macID == mac.macID } }
}

struct MacInfoSection: View {
  @EnvironmentObject var model: AppModel
  let mac: PairedMac
  let waiting: Int

  var body: some View {
    Section {
      LabeledContent("settings.mac.name", value: mac.macName)
      LabeledContent("settings.mac.status") { MacStatusText(mac: mac) }
      if mac.macID == model.activeMacID, case .unavailable(let reason) = model.connection,
        model.discovered.contains(where: { $0.macID == mac.macID })
      {
        Text(reason).font(.footnote).foregroundStyle(Color.snMuted)
      }
      if waiting > 0 {
        LabeledContent("settings.mac.batchesQueue", value: "\(waiting)")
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
            Label("settings.mac.macUse", systemImage: "checkmark").foregroundStyle(Color.snMuted)
          } else {
            Button("settings.mac.useMac") {
              model.activeMacID = mac.macID
              dismiss()
            }
          }
        }
        Section {
          Button("settings.mac.removeMac", role: .destructive) { confirmForget = true }
        } footer: {
          Text("settings.mac.macAlsoRemoveIPhone")
        }
      }
    }
    .navigationTitle(mac?.macName ?? "Mac")  // not localized: product name
    .confirmationDialog(
      "settings.mac.removeTitle \(mac?.macName ?? "Mac")", isPresented: $confirmForget, titleVisibility: .visible
    ) {
      Button("settings.mac.remove", role: .destructive) {
        if let mac { model.forget(mac) }
        dismiss()
      }
      if lastMac, pending > 0 {
        Button("settings.mac.removeClearQueue", role: .destructive) {
          if let mac { model.forget(mac, clearQueue: true) }
          dismiss()
        }
      }
      Button("common.cancel", role: .cancel) {}
    } message: {
      forgetMessage
    }
  }

  @ViewBuilder var forgetMessage: some View {
    if lastMac, pending > 0 || recordingHere {
      Text(
        "settings.mac.iphoneForgetKeyMacQueued"
      )
    } else if waiting > 0 || recordingHere {
      Text(
        "settings.mac.iphoneForgetKeyMac"
      )
    } else {
      Text("settings.mac.iphoneForgetKeyMacConnect")
    }
  }

  var mac: PairedMac? { model.pairedMac(macID) }
  var recordingHere: Bool { model.recording?.macID == macID }
  var waiting: Int { model.queue.filter { $0.macID == macID && $0.status != .delivered }.count }
  var lastMac: Bool { model.pairedMacs.count == 1 }
  /// Undelivered batches that can be deleted (not those being sent).
  var pending: Int { model.queue.filter { $0.status != .delivered && $0.status != .sending }.count }
}
