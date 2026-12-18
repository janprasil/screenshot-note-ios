import Photos
import ScreenshotNoteLink
import SwiftUI

/// Shots of the recording (or of one saved for later): which to send and to which session.
struct ReviewView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  /// Shots saved for later; nil reviews the running recording.
  var saved: SavedRecording?
  @State private var assets: [PHAsset] = []
  @State private var excluded: Set<String> = []
  @State private var loaded = false
  /// Where the shots go; set once loaded, the session open on the Mac first.
  @State private var target: SessionRef?
  @State private var targetTitle = ""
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
        if saved == nil {
          Button("common.continueRecording") {
            model.resumeRecording(); dismiss()
          }.buttonStyle(PrimaryButton())
          Button("review.stopWithoutSending") {
            model.cancelRecording(); popToRoot()
          }.frame(maxWidth: .infinity, minHeight: 44)
        }
      } else {
        ScrollView {
          LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(assets, id: \.localIdentifier) { a in
              Thumb(asset: a, on: !excluded.contains(a.localIdentifier))
                .onTapGesture { toggle(a.localIdentifier) }
            }
          }
        }
        sessionRow
        let n = assets.count - excluded.count
        Button(n > 0 ? "review.sendMac \(n) \(assets.count)" : "review.nothingSelected") {
          checking = true
          Task {
            defer { checking = false }
            let open = await model.openSessionOnMac()
            if let target, let other = ReviewTarget.conflict(open: open, target: target) {
              openOnMac = other
            } else {
              send()
            }
          }
        }
        .buttonStyle(PrimaryButton())
        .disabled(n == 0 || checking || target == nil)
        if saved == nil {
          HStack {
            Button("review.saveForLater") {
              model.saveRecordingForLater(selected); popToRoot()
            }
            .disabled(n == 0)
            .frame(maxWidth: .infinity, minHeight: 44)
            Button("common.continueRecording") {
              model.resumeRecording(); dismiss()
            }.frame(maxWidth: .infinity, minHeight: 44)
          }
        }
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
        target = .existing(id: open.id)
        targetTitle = open.title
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
      if let saved {
        // Shots deleted from Photos meanwhile are left out.
        let found = CaptureLibrary.assets(withIDs: saved.assetIDs)
        assets = saved.assetIDs.compactMap { found[$0] }
      } else {
        assets = model.capturesSinceStart()
      }
      loaded = true
      // Back from the session picker the picked session stays.
      guard target == nil else { return }
      let open = await model.openSessionOnMac()
      let previous = saved == nil ? model.recording : nil
      (target, targetTitle) = ReviewTarget.initial(
        open: open, previous: previous?.target, previousTitle: previous?.targetTitle ?? "")
    }
  }

  /// The target session; leads to the picker.
  var sessionRow: some View {
    NavigationLink {
      SessionPicker(selected: target) { ref, title in
        target = ref
        targetTitle = title
      }
    } label: {
      HStack {
        VStack(alignment: .leading, spacing: 2) {
          Text("common.session").font(.footnote).foregroundStyle(Color.snMuted)
          Text(targetTitle).font(.headline).foregroundStyle(Color.snText)
        }
        Spacer()
        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(Color.snMuted)
      }
      .padding(14).background(Color.snSecondary, in: RoundedRectangle(cornerRadius: 12))
    }
    .buttonStyle(.plain)
    .disabled(target == nil)
  }

  var selected: [PHAsset] { assets.filter { !excluded.contains($0.localIdentifier) } }

  func toggle(_ id: String) {
    if excluded.contains(id) { excluded.remove(id) } else { excluded.insert(id) }
  }

  func send() {
    guard let target else { return }
    if let saved {
      model.sendSaved(saved, assets: selected, target: target, title: targetTitle)
    } else {
      model.finishRecording(sending: selected, target: target, title: targetTitle)
    }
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
