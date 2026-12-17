import Photos
import ScreenshotNoteLink
import SwiftUI

struct ReviewView: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var assets: [PHAsset] = []
  @State private var excluded: Set<String> = []
  @State private var loaded = false

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if loaded && assets.isEmpty {
        Text("Z nahrávání tu nic není").font(.system(size: 28, weight: .bold))
        Text(
          "Ve Fotkách jsme nenašli žádný screenshot ani záznam obrazovky. Možná jsi ho v náhledu smazal, nebo appka vidí jen vybrané fotky."
        )
        .foregroundStyle(Color.snMuted)
        Spacer()
        Button("Pokračovat v nahrávání") {
          model.resumeRecording(); dismiss()
        }.buttonStyle(PrimaryButton())
        Button("Ukončit bez odeslání") {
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
        Button(n > 0 ? "Poslat \(n) z \(assets.count) do Macu" : "Nic není vybráno") {
          model.finishRecording(sending: assets.filter { !excluded.contains($0.localIdentifier) })
          popToRoot()
        }
        .buttonStyle(PrimaryButton())
        .disabled(n == 0)
        Button("Pokračovat v nahrávání") {
          model.resumeRecording(); dismiss()
        }.frame(maxWidth: .infinity, minHeight: 44)
      }
    }
    .padding(.bottom, 12)
    .screen()
    .navigationTitle("Co poslat?")
    .toolbar {
      if !assets.isEmpty {
        Button(excluded.isEmpty ? "Zrušit výběr" : "Vybrat vše") {
          excluded = excluded.isEmpty ? Set(assets.map(\.localIdentifier)) : []
        }
      }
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
    .accessibilityLabel(asset.mediaType == .video ? Text("Záznam obrazovky") : Text("Screenshot"))
    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    .task { image = await CaptureLibrary.thumbnail(asset, size: CGSize(width: 240, height: 500)) }
  }

  var duration: String {
    let s = Int(asset.duration.rounded())
    return String(format: "%d:%02d", s / 60, s % 60)
  }
}
