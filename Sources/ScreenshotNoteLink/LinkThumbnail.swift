import Foundation
import ImageIO

/// Náhled od Macu: jen PNG nebo JPEG do 256 KiB, dekódovaný zmenšeně (nejvýš 640 px).
public enum LinkThumbnail {
  public static let maxBytes = 256 * 1024
  public static let maxPixels = 640

  public static func image(_ data: Data) -> CGImage? {
    guard data.count <= maxBytes, let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
          let type = CGImageSourceGetType(source) as String?, ["public.png", "public.jpeg"].contains(type) else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixels,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}
