import SwiftUI

/// Recording needs Photos; the session is picked at the end, in the review.
struct RecordSetupView: View {
  @State private var hasAccess = CaptureLibrary.access == .full

  var body: some View {
    if hasAccess { StartPointView() } else { PhotosAccessView { hasAccess = true } }
  }
}
