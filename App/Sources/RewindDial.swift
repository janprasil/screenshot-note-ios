import Photos
import ScreenshotNoteLink
import SwiftUI

/// Kitchen timer: dragging around the circle sets 0–60 minutes back.
struct RewindDial: View {
  @Binding var minutes: Int
  private let feedback = UISelectionFeedbackGenerator()

  var body: some View {
    GeometryReader { geo in
      let size = min(geo.size.width, geo.size.height)
      let radius = size / 2
      ZStack {
        Circle().fill(Color.snSurface).shadow(color: .black.opacity(0.08), radius: 12, y: 4)
        Circle().stroke(Color.snBorder, lineWidth: 1)
        // Sector of the set time.
        Circle()
          .trim(from: 0, to: CGFloat(minutes) / 60)
          .stroke(Color.snAccent.opacity(0.18), style: StrokeStyle(lineWidth: radius * 0.5))
          .rotationEffect(.degrees(-90))
          .scaleEffect(x: -1)
          .padding(radius * 0.25)
        ForEach(0..<60, id: \.self) { m in
          Rectangle()
            .fill(m % 5 == 0 ? Color.snText : Color.snMuted.opacity(0.6))
            .frame(width: m % 5 == 0 ? 3 : 1.5, height: m % 5 == 0 ? 12 : 6)
            .offset(y: -radius + (m % 5 == 0 ? 14 : 11))
            .rotationEffect(.degrees(-Double(m) * 6))
        }
        ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { m in
          Text(m == 0 ? "0" : "\(m)")
            .font(.system(size: 15, weight: .semibold).monospacedDigit())
            .foregroundStyle(Color.snText)
            .position(point(minute: m, radius: radius - 36, center: CGPoint(x: radius, y: radius)))
        }
        // The hand.
        Capsule()
          .fill(Color.snAccent)
          .frame(width: 6, height: radius - 54)
          .offset(y: -(radius - 54) / 2)
          .rotationEffect(.degrees(-Double(minutes) * 6))
        Circle().fill(Color.snAccent).frame(width: 18, height: 18)
        Text(minutes == 0 ? "record.start.nowLowercase" : "record.start.minutesBack \(minutes)")
          .font(.system(size: 17, weight: .bold).monospacedDigit())
          .foregroundStyle(Color.snAccent)
          .offset(y: radius * 0.32)
      }
      .frame(width: size, height: size)
      .contentShape(Circle())
      .gesture(
        DragGesture(minimumDistance: 0).onChanged { value in
          let m = RewindDialMath.minutes(dx: value.location.x - radius, dy: value.location.y - radius, current: minutes)
          if m != minutes {
            feedback.selectionChanged()
            minutes = m
          }
        }
      )
      .accessibilityElement()
      .accessibilityLabel("record.start.recordingStart")
      .accessibilityValue(minutes == 0 ? Text("record.start.nowLowercase") : Text("record.start.minutesAgo \(minutes)"))
      .accessibilityAdjustableAction { dir in
        switch dir {
        case .increment: minutes = RewindDialMath.adjusted(minutes, increment: true)
        case .decrement: minutes = RewindDialMath.adjusted(minutes, increment: false)
        @unknown default: break
        }
      }
    }
    .aspectRatio(1, contentMode: .fit)
  }

  // Numbers go counterclockwise, like turning a kitchen timer back.
  func point(minute: Int, radius: CGFloat, center: CGPoint) -> CGPoint {
    let a = -Double(minute) * 6 * .pi / 180
    return CGPoint(x: center.x + radius * sin(a), y: center.y - radius * cos(a))
  }
}
