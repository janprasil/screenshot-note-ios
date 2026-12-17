import ScreenshotNoteLink
import SwiftUI

@main
struct ScreenshotNoteApp: App {
  @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @StateObject private var model = AppModel()
  @State private var invite: PairingInvite?
  @Environment(\.scenePhase) private var scenePhase
  @State private var wasInBackground = false

  var body: some Scene {
    WindowGroup {
      NavigationStack {
        if ProcessInfo.processInfo.arguments.contains("-SNPreviewStart") {
          // Jen pro screenshoty obrazovky se minutkou.
          StartPointView(target: .existing(id: UUID().uuidString), title: "Onboarding v2")
        } else if model.onboarded {
          HomeView()
        } else {
          WelcomeView()
        }
      }
      .id(model.rootID)
      .tint(.snAccent)
      .environmentObject(model)
      // QR kód naskenovaný systémovým Fotoaparátem otevře appku jako universal link; párování se pak potvrzuje.
      .onOpenURL { url in
        // Klepnutí na Live Activity otevře nahrávání, po Ukončit rovnou kontrolu.
        if url.scheme == PairingInvite.scheme, url.host == "recording" {
          model.openRecording(review: model.recording?.endedAt != nil)
        } else if url.scheme == PairingInvite.scheme {
          // Vlastní schéma může zachytit i jiná appka: pozvánka z něj se nepřijímá.
          model.versionNotice = String(localized: "Párovací kód naskenuj přímo ve Screenshot Note (Spárovat s Macem).")
        } else if let outdated = LinkOutdated.of(inviteURL: url) {
          model.versionNotice = outdated.message
        } else {
          invite = PairingInvite(url: url)
        }
      }
      .alert(
        model.versionNotice ?? "",
        isPresented: Binding(get: { model.versionNotice != nil }, set: { if !$0 { model.versionNotice = nil } })
      ) {
        Button("OK", role: .cancel) {}
      }
      .sheet(item: $invite) { PairingView(invite: $0, source: .link).environmentObject(model) }
      .task {
        // Spuštění s -SNDemo otevře ukázku, hodí se pro screenshoty do App Store.
        if ProcessInfo.processInfo.arguments.contains("-SNDemo") { model.enterDemo() }
        if model.onboarded && !model.demo { model.startBrowsing() }
        model.syncLiveActivity()
      }
      .onChange(of: scenePhase) { _, phase in
        // Ovládací centrum nebo systémový dialog appku jen krátce přeruší; obnova až po pozadí.
        switch phase {
        case .background: wasInBackground = true; model.becameInactive()
        case .active where wasInBackground:
          wasInBackground = false
          model.reloadRecording(); model.syncLiveActivity()
          Task { await model.becameActive() }
        case .active: model.becameActiveQuietly(); model.reloadRecording(); model.syncLiveActivity()
        default: break
        }
      }
    }
  }
}
