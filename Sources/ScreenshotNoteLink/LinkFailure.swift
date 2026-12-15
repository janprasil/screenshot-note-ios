import Foundation
import Network

/// Co znamená chyba spojení se službou, která se hlásí `macID` spárovaného Macu.
public enum LinkFailureDisposition: Equatable, Sendable {
  /// Odpověď Macu, který prošel TLS s klíčem iPhonu (odmítnutí, jiná verze protokolu), nebo místní rozhodnutí
  /// iPhonu či uživatele (prošlá pozvánka, odmítnutý kód, nenahrazené párování): platí hned. Z neověřených dat
  /// (Bonjour, spojení bez TLS) tahle dispozice nevzniká.
  case terminal
  /// Služba spojení nedokončila nebo odpověděla nesmyslem; může jít o cizí službu, zkusí se další.
  case tryNextCandidate
  /// TLS odmítnuto: cizí služba se stejným ID, nebo Mac, který iPhone nezná. Zkusí se další.
  case unverifiedTLS
  /// Zrušeno; nic dalšího se nezkouší.
  case cancelled

  /// Zkusit další nalezenou službu se stejným `macID`.
  public var triesNext: Bool { self == .tryNextCandidate || self == .unverifiedTLS }
}

extension Error {
  /// Jediné pravidlo „konečná / zkusit další službu“. Konečná je jen odpověď, kterou mohla poslat služba
  /// s klíčem iPhonu, takže podvržená služba se stejným `macID` hledání skutečného Macu nezastaví.
  public var linkDisposition: LinkFailureDisposition {
    if self is CancellationError { return .cancelled }
    if let nw = self as? NWError {
      if case .tls = nw { return .unverifiedTLS }
      return .tryNextCandidate
    }
    guard let link = self as? PhoneLinkError else { return .tryNextCandidate }
    switch link {
    case .rejected, .outdated: return .terminal
    case .unverified: return .unverifiedTLS
    case .timeout, .closed, .unexpected: return .tryNextCandidate
    }
  }
}
