import Foundation

/// Co udělat s Live Activity, aby odpovídala nahrávání. Bez ActivityKitu, kvůli testům.
public enum LiveActivityPlan {
  public enum Phase: Equatable, Sendable {
    /// Běží nebo je zastaralá, jde aktualizovat.
    case live
    /// Ukončená (tlačítkem nebo limitem iOS), ještě může být vidět.
    case ended
  }

  public struct Existing: Equatable, Sendable {
    public var id: String
    public var key: String
    public var phase: Phase
    public init(id: String, key: String, phase: Phase) { self.id = id; self.key = key; self.phase = phase }
  }

  public enum Step: Equatable, Sendable {
    /// Ukončit a hned schovat.
    case remove(id: String)
    /// Ukončit s výzvou ke kontrole; zůstane chvíli na zamčené obrazovce.
    case showEnded(id: String)
    /// Aktualizovat obsah běžící aktivity.
    case update(id: String)
    /// Spustit novou (jen z popředí).
    case request
  }

  /// `recordingKey` nil = nic se nenahrává. Vypnutý přepínač schová všechno.
  public static func steps(recordingKey: String?, ended: Bool, enabled: Bool, existing: [Existing]) -> [Step] {
    guard let key = recordingKey, enabled else { return existing.map { .remove(id: $0.id) } }
    var steps: [Step] = existing.filter { $0.key != key }.map { .remove(id: $0.id) }
    let mine = existing.filter { $0.key == key }
    let live = mine.filter { $0.phase == .live }
    if ended {
      // Ukončené nahrávání: běžící aktivita přejde do ukončeného stavu, už ukončená zůstane.
      return steps + live.map { .showEnded(id: $0.id) }
    }
    if let current = live.first {
      // Pokračování po Ukončit nebo jen nový obsah; duplicitní aktivity pryč.
      return steps + [.update(id: current.id)] + live.dropFirst().map { .remove(id: $0.id) }
    }
    // Aktivita ukončená limitem iOS (8 h) nebo tlačítkem se nahradí novou.
    steps += mine.map { .remove(id: $0.id) }
    return steps + [.request]
  }
}
