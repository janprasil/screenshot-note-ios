import Foundation

/// Časové smlouvy mezi iPhonem a Macem. iPhone hodnoty používá přímo, Mac z nich odvozuje své rozpočty
/// (např. `captureTimeout - 3`), takže změna jedné strany posune i druhou.
public enum LinkTiming {
  /// Jak dlouho iPhone při párování hledá Mac z pozvánky (Bonjour) a zkouší nově nalezené služby.
  public static let pairDiscoveryTimeout: TimeInterval = 15
  /// Jak dlouho iPhone čeká na běžnou odpověď (seznam displejů, knihovna, potvrzení párování).
  public static let requestTimeout: TimeInterval = 15
  /// Jak dlouho iPhone čeká na výsledek snímku.
  public static let captureTimeout: TimeInterval = 20
  /// Jak dlouho iPhone čeká na výsledek dávky po `batchEnd`.
  public static let batchEndTimeout: TimeInterval = 120
  /// Jak dlouho Mac čeká, až uživatel potvrdí kód na iPhonu.
  public static let pairConfirmTimeout: TimeInterval = 120
  /// iPhone čeká na zavření spojení Macem o minutu déle; pak výzvu s kódem ukončí sám.
  public static let pairConfirmGuard: TimeInterval = pairConfirmTimeout + 60
  /// Mac drží sérii vzdálených snímků bez nového snímku tak dlouho, pak ji uloží sám.
  public static let remoteSeriesLifetime: TimeInterval = 30 * 60
  /// iPhone zapomene rozpracovanou sérii o 5 min dřív než Mac, aby nenavazoval na sérii, kterou Mac už uložil
  /// (oba počítají od posledního snímku, každý svými hodinami). iPhone stáří kontroluje při obnově uložené série.
  public static let phoneSeriesLifetime: TimeInterval = remoteSeriesLifetime - 5 * 60
}
