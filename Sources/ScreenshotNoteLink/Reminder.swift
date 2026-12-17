import Foundation

/// Reminder of a long recording: after 2 h, and after "Continue" always another 2 h.
public enum RecordingReminder {
  public static let interval: TimeInterval = 2 * 3600
  /// A closer time is not scheduled; the notification would come right after the answer.
  public static let minimumLead: TimeInterval = 60

  /// The next multiple of the interval from the start, at the earliest `minimumLead` from now.
  public static func nextFire(startedAt: Date, now: Date = Date()) -> Date {
    let earliest = now.addingTimeInterval(minimumLead)
    let elapsed = earliest.timeIntervalSince(startedAt)
    // A start in the future (clock moved) counts as now.
    guard elapsed > 0 else { return max(startedAt, now).addingTimeInterval(interval) }
    let steps = max(1, (elapsed / interval).rounded(.up))
    return startedAt.addingTimeInterval(steps * interval)
  }

  /// Whole hours of recording at the reminder date, for the notification text.
  public static func hours(startedAt: Date, at fire: Date) -> Int {
    max(1, Int((fire.timeIntervalSince(startedAt) / 3600).rounded()))
  }
}
