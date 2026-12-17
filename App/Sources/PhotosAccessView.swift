import Photos
import ScreenshotNoteLink
import SwiftUI

struct PhotosAccessView: View {
  var onDone: () -> Void
  @State private var access = CaptureLibrary.access

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text(
        access == .limited
          ? "Vidíme jen vybrané fotky" : access == .denied ? "Bez Fotek nahrávání nejde" : "Přístup k Fotkám"
      )
      .font(.system(size: 28, weight: .bold))
      Text(
        access == .undetermined
          ? "Po ukončení nahrávání vybereme z Fotek screenshoty a záznamy obrazovky z té doby. Zvol „Povolit plný přístup“, s výběrem jen některých fotek nové screenshoty neuvidíme."
          : "Nové screenshoty do výběru nepatří, takže je po nahrávání nenajdeme. Povol v Nastavení plný přístup."
      )
      .foregroundStyle(Color.snMuted)
      Spacer()
      Button(access == .undetermined ? "Pokračovat" : "Otevřít Nastavení") {
        if access == .undetermined {
          Task {
            access = await CaptureLibrary.requestAccess(); if access == .full { onDone() }
          }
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
