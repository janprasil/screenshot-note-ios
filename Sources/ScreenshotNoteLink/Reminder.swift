import Foundation

/// Připomínka dlouhého nahrávání: po 2 h, a po „Pokračovat“ vždy o další 2 h.
public enum RecordingReminder {
  public static let interval: TimeInterval = 2 * 3600
  /// Bližší termín se už neplánuje; oznámení by přišlo hned po odpovědi.
  public static let minimumLead: TimeInterval = 60

  /// Další násobek intervalu od začátku, nejdřív za `minimumLead` od teď.
  public static func nextFire(startedAt: Date, now: Date = Date()) -> Date {
    let earliest = now.addingTimeInterval(minimumLead)
    let elapsed = earliest.timeIntervalSince(startedAt)
    // Začátek v budoucnu (posunuté hodiny) se bere jako teď.
    guard elapsed > 0 else { return max(startedAt, now).addingTimeInterval(interval) }
    let steps = max(1, (elapsed / interval).rounded(.up))
    return startedAt.addingTimeInterval(steps * interval)
  }

  /// Celé hodiny nahrávání k datu připomínky, pro text oznámení.
  public static func hours(startedAt: Date, at fire: Date) -> Int {
    max(1, Int((fire.timeIntervalSince(startedAt) / 3600).rounded()))
  }
}
