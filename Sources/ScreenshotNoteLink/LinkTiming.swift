import Foundation

/// Timing contracts between the iPhone and the Mac. The iPhone uses the values directly, the Mac derives its budgets
/// from them (e.g. `captureTimeout - 3`), so changing one side moves the other too.
public enum LinkTiming {
  /// How long the iPhone looks for the invite's Mac (Bonjour) during pairing and tries newly found services.
  public static let pairDiscoveryTimeout: TimeInterval = 15
  /// How long the iPhone waits for a regular answer (display list, library, pairing confirmation).
  public static let requestTimeout: TimeInterval = 15
  /// How long the iPhone waits for a shot result.
  public static let captureTimeout: TimeInterval = 20
  /// How long the iPhone waits for a batch result after `batchEnd`.
  public static let batchEndTimeout: TimeInterval = 120
  /// How long the Mac waits for the user to confirm the code on the iPhone.
  public static let pairConfirmTimeout: TimeInterval = 120
  /// The iPhone waits for the Mac to close the connection a minute longer; then it ends the code prompt itself.
  public static let pairConfirmGuard: TimeInterval = pairConfirmTimeout + 60
  /// The Mac keeps a remote series without a new shot this long, then saves it by itself.
  public static let remoteSeriesLifetime: TimeInterval = 30 * 60
  /// The iPhone forgets a series in progress 5 min before the Mac so it does not continue a series the Mac already
  /// saved
  /// (both count from the last shot, each with its own clock). The iPhone checks the age when restoring a saved series.
  public static let phoneSeriesLifetime: TimeInterval = remoteSeriesLifetime - 5 * 60
}
