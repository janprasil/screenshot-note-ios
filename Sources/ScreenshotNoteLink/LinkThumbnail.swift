import Foundation
import ImageIO

/// Náhled od Macu: jen PNG nebo JPEG do 256 KiB, dekódovaný zmenšeně (nejvýš 640 px).
public enum LinkThumbnail {
  public static let maxBytes = 256 * 1024
  public static let maxPixels = 640
  public static let maxSourceSide = 4096
  public static let maxSourcePixels = 16_000_000

  public static func image(_ data: Data) -> CGImage? {
    guard data.count <= maxBytes, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(type),
          // Rozměry z hlavičky; obří obrázek by se při zmenšení dekódoval celý.
          let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
          let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
          width > 0, height > 0, width <= maxSourceSide, height <= maxSourceSide, width * height <= maxSourcePixels else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}
