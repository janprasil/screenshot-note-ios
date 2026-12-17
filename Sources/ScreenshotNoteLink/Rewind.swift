import Foundation

/// Kitchen timer backwards: finger position on the circle → 0–60 minutes.
public enum RewindDialMath {
  public static let maxMinutes = 60
  /// Step for VoiceOver and buttons.
  public static let step = 5

  /// `dx`, `dy` from the center (y axis down). Counterclockwise from twelve = time back.
  /// Does not jump across zero from 0 to 59 or back.
  public static func minutes(dx: Double, dy: Double, current: Int) -> Int {
    var angle = atan2(-dx, -dy) * 180 / .pi
    if angle < 0 { angle += 360 }
    var minutes = Int((angle / 6).rounded()) % 60
    if current <= 10 && minutes >= 50 { minutes = 0 }
    if current >= 50 && minutes <= 10 { minutes = maxMinutes }
    return minutes
  }

  /// Adjusting with VoiceOver: by five minutes, within 0–60.
  public static func adjusted(_ minutes: Int, increment: Bool) -> Int {
    increment ? min(maxMinutes, minutes + step) : max(0, minutes - step)
  }
}
