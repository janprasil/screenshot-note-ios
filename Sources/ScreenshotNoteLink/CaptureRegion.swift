import CoreGraphics
import Foundation

/// Display region for a remote shot: a rectangle in 0–1 fractions, origin top left.
/// An older Mac does not know the field and captures the whole display.
public struct CaptureRegion: Codable, Equatable, Sendable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  /// A smaller region is most likely a mistake (a tap instead of a circle).
  public static let minimumFraction = 0.02

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  /// Rectangle around a finger stroke; points as 0–1 fractions, clipped to the area.
  /// nil when the stroke is too small or entirely outside the area.
  public static func enclosing(_ points: [CGPoint]) -> CaptureRegion? {
    let clamped = points.filter { $0.x.isFinite && $0.y.isFinite }.map {
      CGPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1))
    }
    guard let minX = clamped.map(\.x).min(), let maxX = clamped.map(\.x).max(),
      let minY = clamped.map(\.y).min(), let maxY = clamped.map(\.y).max()
    else { return nil }
    let region = CaptureRegion(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    return region.isWellFormed ? region : nil
  }

  /// Inside the area and not smaller than `minimumFraction` on each side.
  public var isWellFormed: Bool {
    let values = [x, y, width, height]
    guard values.allSatisfy(\.isFinite) else { return false }
    let tolerance = 1e-9
    return x >= 0 && y >= 0 && width >= Self.minimumFraction && height >= Self.minimumFraction
      && x + width <= 1 + tolerance && y + height <= 1 + tolerance
  }

  /// Region in display points (`bounds` with origin top left, like global Quartz coordinates), rounded outward.
  /// nil for an invalid region: the Mac then captures the whole display.
  public func rect(in bounds: CGRect) -> CGRect? {
    guard isWellFormed, bounds.width > 0, bounds.height > 0 else { return nil }
    let raw = CGRect(
      x: bounds.minX + x * bounds.width, y: bounds.minY + y * bounds.height,
      width: width * bounds.width, height: height * bounds.height)
    let rounded = CGRect(
      x: raw.minX.rounded(.down), y: raw.minY.rounded(.down),
      width: raw.maxX.rounded(.up) - raw.minX.rounded(.down), height: raw.maxY.rounded(.up) - raw.minY.rounded(.down))
    let result = rounded.intersection(bounds)
    return result.isNull || result.isEmpty ? nil : result
  }
}
