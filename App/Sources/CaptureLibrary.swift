import CryptoKit
import Photos
import ScreenshotNoteLink
import UIKit

/// Screenshots and screen recordings from Photos.
enum CaptureLibrary {
  enum Access { case full, limited, denied, undetermined }

  static var access: Access {
    switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
    case .authorized: return .full
    case .limited: return .limited
    case .notDetermined: return .undetermined
    default: return .denied
    }
  }

  static func requestAccess() async -> Access {
    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    return access
  }

  static func kind(of asset: PHAsset) -> ItemKind? {
    if asset.mediaType == .image, asset.mediaSubtypes.contains(.photoScreenshot) { return .screenshot }
    if asset.mediaType == .video, asset.mediaSubtypes.contains(.videoScreenRecording) { return .screenRecording }
    return nil
  }

  /// Shots and recordings taken within the recording window, oldest first.
  static func captures(from start: Date, to end: Date) -> [PHAsset] {
    let options = PHFetchOptions()
    options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate <= %@", start as NSDate, end as NSDate)
    options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
    var out: [PHAsset] = []
    PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
      if kind(of: asset) != nil { out.append(asset) }
    }
    return out
  }

  static func assets(withIDs ids: [String]) -> [String: PHAsset] {
    var out: [String: PHAsset] = [:]
    PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil).enumerateObjects { a, _, _ in
      out[a.localIdentifier] = a
    }
    return out
  }

  static func thumbnail(_ asset: PHAsset, size: CGSize) async -> UIImage? {
    await withCheckedContinuation { c in
      let o = PHImageRequestOptions()
      o.deliveryMode = .highQualityFormat
      o.isNetworkAccessAllowed = true
      PHImageManager.default().requestImage(for: asset, targetSize: size, contentMode: .aspectFill, options: o) {
        image, _ in
        c.resume(returning: image)
      }
    }
  }

  /// Exports the current version of the item (also after editing in Photos) to a temporary file.
  struct UnsupportedType: Error {}

  static func fileExtension(for uti: String, kind: ItemKind) -> String? {
    switch (kind, uti) {
    case (.screenshot, "public.png"): "png"
    case (.screenshot, "public.jpeg"): "jpg"
    case (.screenshot, "public.heic"), (.screenshot, "public.heif"): "heic"
    case (.screenRecording, "com.apple.quicktime-movie"): "mov"
    case (.screenRecording, "public.mpeg-4"): "mp4"
    default: nil
    }
  }

  static func export(_ asset: PHAsset, to directory: URL) async throws -> (URL, ItemHeader) {
    guard let kind = kind(of: asset) else { throw CocoaError(.fileReadUnsupportedScheme) }
    let resources = PHAssetResource.assetResources(for: asset)
    let preferred: [PHAssetResourceType] = kind == .screenshot ? [.fullSizePhoto, .photo] : [.fullSizeVideo, .video]
    guard let resource = preferred.lazy.compactMap({ t in resources.first { $0.type == t } }).first else {
      throw CocoaError(.fileNoSuchFile)
    }
    // The type comes from the content in Photos, not the file name; other formats are not sent.
    guard let ext = fileExtension(for: resource.uniformTypeIdentifier, kind: kind) else { throw UnsupportedType() }
    let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension(ext)
    let options = PHAssetResourceRequestOptions()
    options.isNetworkAccessAllowed = true
    try await PHAssetResourceManager.default().writeData(for: resource, toFile: url, options: options)
    // Fingerprint in chunks; screen recordings tend to be large.
    let fh = try FileHandle(forReadingFrom: url)
    defer { try? fh.close() }
    var hasher = SHA256()
    var size: Int64 = 0
    while let chunk = try fh.read(upToCount: 1 << 20), !chunk.isEmpty {
      hasher.update(data: chunk)
      size += Int64(chunk.count)
    }
    let header = ItemHeader(
      id: asset.localIdentifier, kind: kind, createdAt: asset.creationDate ?? Date(), byteCount: size,
      sha256: Data(hasher.finalize()), fileExtension: url.pathExtension.lowercased())
    return (url, header)
  }
}
