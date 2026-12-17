import Photos
import ScreenshotNoteLink
import SwiftUI

struct RecordSetupView: View {
  @EnvironmentObject var model: AppModel
  @State private var askPhotos = false
  @State private var picked: (ref: SessionRef, title: String)?
  @State private var chooseStart = false

  var body: some View {
    SessionPicker(dismissOnPick: false) { ref, title in
      picked = (ref, title)
      if CaptureLibrary.access == .full { chooseStart = true } else { askPhotos = true }
    }
    .navigationDestination(isPresented: $chooseStart) {
      if let picked { StartPointView(target: picked.ref, title: picked.title) }
    }
    .sheet(isPresented: $askPhotos) {
      PhotosAccessView {
        askPhotos = false; chooseStart = true
      }
    }
  }
}
