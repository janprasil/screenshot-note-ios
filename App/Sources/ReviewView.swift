import Photos
import ScreenshotNoteLink
import SwiftUI

struct ReviewView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var assets: [PHAsset] = []
  @State private var excluded: Set<String> = []
  @State private var loaded = false
  /// The open session is being checked before sending.
  @State private var checking = false
  /// Another session is open on the Mac; sending waits for the user's choice.
  @State private var openOnMac: SessionInfo?

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if loaded && assets.isEmpty {
        Text("review.nothingFromRecording").font(.system(size: 28, weight: .bold))
        Text(
          "review.weDidNotFind"
        )
        .foregroundStyle(Color.snMuted)
        Spacer()
        Button("common.continueRecording") {
          model.resumeRecording(); dismiss()
        }.buttonStyle(PrimaryButton())
        Button("review.stopWithoutSending") {
          model.cancelRecording(); popToRoot()
        }.frame(maxWidth: .infinity, minHeight: 44)
      } else {
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(assets, id: \.localIdentifier) { a in
              Thumb(asset: a, on: !excluded.contains(a.localIdentifier))
                .onTapGesture { toggle(a.localIdentifier) }
            }
          }
        }
        let n = assets.count - excluded.count
        Button(n > 0 ? "review.sendMac \(n) \(assets.count)" : "review.nothingSelected") {
          checking = true
          Task {
            defer { checking = false }
            if let open = await model.openSessionElsewhere() { openOnMac = open } else { send() }
          }
        }
        .buttonStyle(PrimaryButton())
        .disabled(n == 0 || checking)
        Button("common.continueRecording") {
          model.resumeRecording(); dismiss()
        }.frame(maxWidth: .infinity, minHeight: 44)
      }
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("review.whatSend")
    .toolbar {
      if !assets.isEmpty {
        Button(excluded.isEmpty ? "review.deselectAll" : "review.selectAll") {
          excluded = excluded.isEmpty ? Set(assets.map(\.localIdentifier)) : []
        }
      }
    }
    .alert(
      "review.openOnMac.title",
      isPresented: Binding(get: { openOnMac != nil }, set: { if !$0 { openOnMac = nil } }),
      presenting: openOnMac
    ) { open in
      Button("review.openOnMac.add") {
        model.retargetRecording(to: open)
        send()
      }
      Button("common.cancel", role: .cancel) {}
    } message: { open in
      Text("review.openOnMac.message \(open.title)")
    }
    .onAppear { model.reviewVisible = true }
    .onDisappear { model.reviewVisible = false }
    .task {
      if CaptureLibrary.access == .undetermined { _ = await CaptureLibrary.requestAccess() }
      assets = model.capturesSinceStart()
      loaded = true
    }
  }

  func toggle(_ id: String) {
    if excluded.contains(id) { excluded.remove(id) } else { excluded.insert(id) }
  }

  func send() {
    model.finishRecording(sending: assets.filter { !excluded.contains($0.localIdentifier) })
    popToRoot()
  }

  func popToRoot() { model.popToRoot() }
}

struct Thumb: View {
  let asset: PHAsset
  let on: Bool
  @State private var image: UIImage?

  var body: some View {
    ZStack(alignment: .topTrailing) {
      Color.snSecondary
      if let image { Image(uiImage: image).resizable().scaledToFill() }
      Image(systemName: on ? "checkmark.circle.fill" : "circle")
        .font(.title3).foregroundStyle(on ? Color.snPrimary : Color.white).background(
          Circle().fill(Color.white).padding(2)
        ).padding(5)
      if asset.mediaType == .video {
        Label(duration, systemImage: "play.fill").font(.caption2.weight(.semibold)).foregroundStyle(.white)
          .padding(.horizontal, 6).padding(.vertical, 2).background(
            Color.snHero.opacity(0.85), in: RoundedRectangle(cornerRadius: 6)
          )
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading).padding(5)
      }
    }
    .frame(height: 168)
    .clipShape(RoundedRectangle(cornerRadius: 10))
    .overlay(RoundedRectangle(cornerRadius: 10).stroke(on ? Color.snPrimary : Color.snBorder, lineWidth: 2))
    .opacity(on ? 1 : 0.5)
    .accessibilityElement()
    .accessibilityLabel(asset.mediaType == .video ? Text("review.screenRecording") : Text("review.screenshot"))
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .task { image = await CaptureLibrary.thumbnail(asset, size: CGSize(width: 240, height: 500)) }
  }

  var duration: String {
    let s = Int(asset.duration.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}
