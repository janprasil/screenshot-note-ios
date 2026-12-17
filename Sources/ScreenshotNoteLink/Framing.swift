import Foundation

/// Frame on the wire: 4 B header length, 4 B body length (big endian), JSON message, body.
public struct Frame: Equatable, Sendable {
  public var message: LinkMessage
  public var body: Data

  public init(_ message: LinkMessage, body: Data = Data()) {
    self.message = message
    self.body = body
  }
}

public enum FramingError: Error, Equatable {
  case headerTooLarge(Int)
  case bodyTooLarge(Int)
  case malformedMessage
  case unexpectedBody
}

extension LinkMessage {
  /// Only file chunks have a body.
  var allowsBody: Bool {
    if case .chunk = self { return true }
    return false
  }
}

public enum FrameCodec {
  public static let maxHeader = 1 << 20
  public static let maxBody = 4 << 20
  /// Size of a file chunk in transfer.
  public static let chunkSize = 256 * 1024

  static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.dateEncodingStrategy = .millisecondsSince1970
    return e
  }()

  static let decoder: JSONDecoder = {
    let d = JSONDecoder()
    d.dateDecodingStrategy = .millisecondsSince1970
    return d
  }()

  public static func encode(_ frame: Frame) throws -> Data {
    let header = try encoder.encode(frame.message)
    guard header.count <= maxHeader else { throw FramingError.headerTooLarge(header.count) }
    guard frame.body.count <= maxBody else { throw FramingError.bodyTooLarge(frame.body.count) }
    guard frame.body.isEmpty || frame.message.allowsBody else { throw FramingError.unexpectedBody }
    var out = Data(capacity: 8 + header.count + frame.body.count)
    out.append(contentsOf: bigEndian(UInt32(header.count)))
    out.append(contentsOf: bigEndian(UInt32(frame.body.count)))
    out.append(header)
    out.append(frame.body)
    return out
  }

  private static func bigEndian(_ v: UInt32) -> [UInt8] {
    [UInt8(v >> 24 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 8 & 0xff), UInt8(v & 0xff)]
  }
}

/// Assembles frames from an arbitrarily split byte stream.
public struct FrameDecoder {
  private var buffer = Data()

  public init() {}

  public mutating func feed(_ data: Data) throws -> [Frame] {
    try feedSized(data).map(\.frame)
  }

  /// Frames with their size on the wire, for the receive limit.
  mutating func feedSized(_ data: Data) throws -> [(frame: Frame, size: Int)] {
    buffer.append(data)
    var frames: [(frame: Frame, size: Int)] = []
    while buffer.count >= 8 {
      let start = buffer.startIndex
      let headerLen = Int(readUInt32(at: start))
      let bodyLen = Int(readUInt32(at: start + 4))
      guard headerLen <= FrameCodec.maxHeader else { throw FramingError.headerTooLarge(headerLen) }
      guard bodyLen <= FrameCodec.maxBody else { throw FramingError.bodyTooLarge(bodyLen) }
      guard buffer.count >= 8 + headerLen + bodyLen else { break }
      let headerRange = (start + 8)..<(start + 8 + headerLen)
      let bodyRange = headerRange.upperBound..<(headerRange.upperBound + bodyLen)
      let message: LinkMessage
      do {
        message = try FrameCodec.decoder.decode(LinkMessage.self, from: buffer.subdata(in: headerRange))
      } catch {
        throw FramingError.malformedMessage
      }
      guard bodyLen == 0 || message.allowsBody else { throw FramingError.unexpectedBody }
      frames.append((Frame(message, body: buffer.subdata(in: bodyRange)), 8 + headerLen + bodyLen))
      buffer = buffer.subdata(in: bodyRange.upperBound..<buffer.endIndex)
    }
    return frames
  }

  private func readUInt32(at index: Data.Index) -> UInt32 {
    buffer[index..<(index + 4)].reduce(0) { $0 << 8 | UInt32($1) }
  }
}
