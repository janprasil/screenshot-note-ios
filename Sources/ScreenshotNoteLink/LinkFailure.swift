import Foundation
import Network

/// What a connection error means for a service that announces the `macID` of the paired Mac.
public enum LinkFailureDisposition: Equatable, Sendable {
  /// An answer from a Mac that passed TLS with the iPhone's key (rejection, another protocol version), or a local
  /// decision
  /// of the iPhone or the user (expired invite, declined code, pairing not replaced): applies right away. Unverified
  /// data
  /// (Bonjour, connections without TLS) never produce this disposition.
  case terminal
  /// The service did not finish the connection or answered nonsense; it may be another service, the next one is tried.
  case tryNextCandidate
  /// TLS rejected: another service with the same ID, or a Mac that does not know this iPhone. The next one is tried.
  case unverifiedTLS
  /// Cancelled; nothing else is tried.
  case cancelled

  /// Try the next service found with the same `macID`.
  public var triesNext: Bool { self == .tryNextCandidate || self == .unverifiedTLS }
}

extension Error {
  /// The single "final / try the next service" rule. Final is only an answer that a service with the iPhone's key
  /// could have sent, so a fake service with the same `macID` does not stop the search for the real Mac.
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
