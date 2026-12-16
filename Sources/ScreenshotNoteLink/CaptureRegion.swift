import CoreGraphics
import Foundation

/// Výřez displeje pro vzdálený snímek: obdélník v poměrech 0–1, počátek vlevo nahoře.
/// Starší Mac pole nezná a vyfotí celý displej.
public struct CaptureRegion: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  /// Menší výřez je nejspíš omyl (ťuknutí místo kroužku).
  public static let minimumFraction = 0.02

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  /// Obdélník kolem tahu prstem; body v poměrech 0–1, mimo plochu se ořízne.
  /// nil, když je tah moc malý nebo celý mimo plochu.
  public static func enclosing(_ points: [CGPoint]) -> CaptureRegion? {
    let clamped = points.filter { $0.x.isFinite && $0.y.isFinite }.map { CGPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) }
    guard let minX = clamped.map(\.x).min(), let maxX = clamped.map(\.x).max(),
          let minY = clamped.map(\.y).min(), let maxY = clamped.map(\.y).max() else { return nil }
    let region = CaptureRegion(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    return region.isWellFormed ? region : nil
  }

  /// Uvnitř plochy a ne menší než `minimumFraction` na každé straně.
  public var isWellFormed: Bool {
    let values = [x, y, width, height]
    guard values.allSatisfy(\.isFinite) else { return false }
    let tolerance = 1e-9
    return x >= 0 && y >= 0 && width >= Self.minimumFraction && height >= Self.minimumFraction
      && x + width <= 1 + tolerance && y + height <= 1 + tolerance
  }

  /// Výřez v bodech displeje (`bounds` s počátkem vlevo nahoře, jako globální souřadnice Quartz), zaokrouhlený navenek.
  /// nil pro nevalidní výřez: Mac pak vyfotí celý displej.
  public func rect(in bounds: CGRect) -> CGRect? {
    guard isWellFormed, bounds.width > 0, bounds.height > 0 else { return nil }
    let raw = CGRect(x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height,
                     width: width * bounds.width, height: height * bounds.height)
    let rounded = CGRect(x: raw.minX.rounded(.down), y: raw.minY.rounded(.down),
                         width: raw.maxX.rounded(.up) - raw.minX.rounded(.down), height: raw.maxY.rounded(.up) - raw.minY.rounded(.down))
    let result = rounded.intersection(bounds)
    return result.isNull || result.isEmpty ? nil : result
  }
}
