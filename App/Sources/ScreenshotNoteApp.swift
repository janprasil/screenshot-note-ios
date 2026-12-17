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
          // Only for screenshots of the timer screen.
          StartPointView(target: .existing(id: UUID().uuidString), title: DemoData.library.sessions[0].title)
        } else if model.onboarded {
          HomeView()
        } else {
          WelcomeView()
        }
      }
      .id(model.rootID)
      .tint(.snAccent)
      .environmentObject(model)
      // A QR code scanned with the system Camera opens the app as a universal link; pairing is then confirmed.
      .onOpenURL { url in
        // A tap on the Live Activity opens the recording, after Stop the review directly.
        if url.scheme == PairingInvite.scheme, url.host == "recording" {
          model.openRecording(review: model.recording?.endedAt != nil)
        } else if url.scheme == PairingInvite.scheme {
          // Another app can claim the custom scheme too: invites from it are not accepted.
          model.versionNotice = String(
            localized: "app.scanPairingCodeDirectly",
            defaultValue: "Scan the pairing code directly in Screenshot Note (Pair with Mac).")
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
        Button("common.ok", role: .cancel) {}
      }
      .sheet(item: $invite) { PairingView(invite: $0, source: .link).environmentObject(model) }
      .task {
        // Launching with -SNDemo opens the demo, useful for App Store screenshots.
        if ProcessInfo.processInfo.arguments.contains("-SNDemo") { model.enterDemo() }
        if model.onboarded && !model.demo { model.startBrowsing() }
        model.syncLiveActivity()
      }
      .onChange(of: scenePhase) { _, phase in
        // Control Center or a system dialog only briefly interrupts the app; refresh only after the background.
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
