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
          ? "record.photos.weSeeSelectedPhotos"
          : access == .denied ? "record.photos.recordingNeedsPhotos" : "record.photos.photosAccess"
      )
      .font(.system(size: 28, weight: .bold))
      Text(
        access == .undetermined
          ? "record.photos.whenRecordingEndsWe"
          : "record.photos.newScreenshotsNotPart"
      )
      .foregroundStyle(Color.snMuted)
      Spacer()
      Button(access == .undetermined ? "common.continue" : "record.photos.openSettings") {
        if access == .undetermined {
          Task {
            access = await CaptureLibrary.requestAccess(); if access == .full { onDone() }
          }
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
          UIApplication.shared.open(url)
        }
      }
      .buttonStyle(PrimaryButton())
      Button("record.photos.notNow") { onDone() }.frame(maxWidth: .infinity, minHeight: 44)
    }
    .padding(24)
    .background(Color.snBackground)
  }
}
