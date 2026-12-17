import ScreenshotNoteLink
import SwiftUI

/// Výběr výřezu: na náhledu displeje se prstem zakroužkuje oblast, Mac vyfotí obdélník kolem ní.
/// Náhled je orientační; Mac fotí živou obrazovku až po potvrzení.
struct RegionPicker: View {
  @EnvironmentObject var model: AppModel
  @Environment(\.dismiss) private var dismiss
  let display: DisplayInfo
  var onShoot: (CaptureRegion) -> Void
  /// Body tahu v poměrech 0–1.
  @State private var stroke: [CGPoint] = []
  @State private var region: CaptureRegion?

  /// Nejnovější náhled; seznam displejů se při otevření obnoví.
  var current: DisplayInfo { model.displays.first { $0.id == display.id } ?? display }

  var body: some View {
    NavigationStack {
      VStack(spacing: 16) {
        Text("remote.region.circleWhatCapture").font(.subheadline).foregroundStyle(Color.snMuted)
        Spacer(minLength: 0)
        canvas
          .aspectRatio(CGFloat(max(current.width, 1)) / CGFloat(max(current.height, 1)), contentMode: .fit)
          .frame(maxWidth: .infinity)
        Spacer(minLength: 0)
        Button("remote.captureRegion") {
          guard let region else { return }
          dismiss()
          onShoot(region)
        }
        .buttonStyle(PrimaryButton())
        .disabled(region == nil)
        .opacity(region == nil ? 0.5 : 1)
      }
      .padding(20)
      .screen()
      .navigationTitle(current.name)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("common.cancel") { dismiss() } }
        if region != nil {
          ToolbarItem(placement: .primaryAction) {
            Button("remote.region.again") {
              stroke = []; region = nil
            }
          }
        }
      }
      .task { await model.refreshDisplays() }
    }
  }

  var canvas: some View {
    GeometryReader { geo in
      let size = geo.size
      ZStack {
        preview.frame(width: size.width, height: size.height)
        // Mimo výřez ztmavené.
        if let region {
          let rect = CGRect(
            x: region.x * size.width, y: region.y * size.height, width: region.width * size.width,
            height: region.height * size.height)
          Path { p in
            p.addRect(CGRect(origin: .zero, size: size)); p.addRect(rect)
          }
          .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
          Rectangle().path(in: rect).stroke(Color.snHeroCTA, lineWidth: 2)
        }
        Path { p in
          guard let first = stroke.first else { return }
          p.move(to: CGPoint(x: first.x * size.width, y: first.y * size.height))
          for point in stroke.dropFirst() { p.addLine(to: CGPoint(x: point.x * size.width, y: point.y * size.height)) }
        }
        .stroke(Color.snHeroCTA, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
      }
      .clipShape(RoundedRectangle(cornerRadius: 8))
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { value in
            // Nový tah začíná znovu.
            if value.translation == .zero || region != nil { stroke = []; region = nil }
            stroke.append(CGPoint(x: value.location.x / size.width, y: value.location.y / size.height))
          }
          .onEnded { _ in
            region = CaptureRegion.enclosing(stroke)
            // Neplatný tah se nespojí s dalším.
            if region == nil { stroke = [] }
          }
      )
      .accessibilityElement()
      .accessibilityLabel("remote.region.displayPreview")
      .accessibilityHint("remote.region.circleAreaFinger")
    }
  }

  @ViewBuilder var preview: some View {
    if let data = current.thumbnail, let image = LinkThumbnail.image(data) {
      Image(decorative: image, scale: 1).resizable().interpolation(.medium)
    } else {
      ZStack {
        Color.snSecondary
        Image(systemName: "display").font(.system(size: 40)).foregroundStyle(Color.snMuted)
      }
    }
  }
}
