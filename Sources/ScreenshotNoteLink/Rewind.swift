import Foundation

/// Kuchyňská minutka zpět: poloha prstu na kruhu → 0–60 minut.
public enum RewindDialMath {
  public static let maxMinutes = 60
  /// Krok VoiceOveru a tlačítek.
  public static let step = 5

  /// `dx`, `dy` od středu (osa y dolů). Proti směru hodinek od dvanácté = čas zpátky.
  /// Přes nulu nepřeskočí z 0 na 59 ani obráceně.
  public static func minutes(dx: Double, dy: Double, current: Int) -> Int {
    var angle = atan2(-dx, -dy) * 180 / .pi
    if angle < 0 { angle += 360 }
    var minutes = Int((angle / 6).rounded()) % 60
    if current <= 10 && minutes >= 50 { minutes = 0 }
    if current >= 50 && minutes <= 10 { minutes = maxMinutes }
    return minutes
  }

  /// Úprava přes VoiceOver: po pěti minutách, v mezích 0–60.
  public static func adjusted(_ minutes: Int, increment: Bool) -> Int {
    increment ? min(maxMinutes, minutes + step) : max(0, minutes - step)
  }
}
