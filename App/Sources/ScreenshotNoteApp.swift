import ScreenshotNoteLink
import SwiftUI

@main
struct ScreenshotNoteApp: App {
  @StateObject private var model = AppModel()
  @State private var invite: PairingInvite?

  var body: some Scene {
    WindowGroup {
      NavigationStack {
        if model.onboarded {
          HomeView()
        } else {
          WelcomeView()
        }
      }
      .id(model.rootID)
      .tint(.snAccent)
      .environmentObject(model)
      // QR kód naskenovaný systémovým Fotoaparátem otevře appku touto adresou.
      .onOpenURL { url in invite = PairingInvite(url: url) }
      .sheet(item: $invite) { PairingView(invite: $0).environmentObject(model) }
      .task {
        // Spuštění s -SNDemo otevře ukázku, hodí se pro screenshoty do App Store.
        if ProcessInfo.processInfo.arguments.contains("-SNDemo") { model.enterDemo() }
        if model.onboarded && !model.demo { model.startBrowsing() }
      }
    }
  }
}
