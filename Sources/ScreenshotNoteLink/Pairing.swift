import CryptoKit
import Foundation

/// Pozvánka v QR kódu na Macu. Platí krátce a jen pro jedno spárování.
public struct PairingInvite: Equatable, Sendable, Identifiable {
  public var id: UUID { inviteID }

  public static let scheme = "screenshotnote-link"
  public static let lifetime: TimeInterval = 5 * 60

  public var inviteID: UUID
  public var macID: UUID
  public var macName: String
  public var secret: Data
  public var expiresAt: Date

  public init(inviteID: UUID = UUID(), macID: UUID, macName: String, secret: Data = LinkCrypto.randomBytes(32), expiresAt: Date = Date().addingTimeInterval(PairingInvite.lifetime)) {
    self.inviteID = inviteID
    self.macID = macID
    self.macName = macName
    self.secret = secret
    self.expiresAt = expiresAt
  }

  public func isExpired(at now: Date = Date()) -> Bool { now >= expiresAt }

  /// TLS identita, pod kterou se iPhone při párování připojí.
  public var pskIdentity: String { "pair.\(inviteID.uuidString.lowercased())" }

  public var psk: SymmetricKey { LinkCrypto.derive(secret, info: "sn-link-pair-psk") }

  public var url: URL {
    var c = URLComponents()
    c.scheme = Self.scheme
    c.host = "pair"
    c.queryItems = [
      URLQueryItem(name: "v", value: String(linkProtocolVersion)),
      URLQueryItem(name: "id", value: inviteID.uuidString),
      URLQueryItem(name: "mac", value: macID.uuidString),
      URLQueryItem(name: "n", value: macName),
      URLQueryItem(name: "s", value: LinkCrypto.base64url(secret)),
      URLQueryItem(name: "exp", value: String(Int(expiresAt.timeIntervalSince1970))),
    ]
    return c.url!
  }

  /// Verze protokolu z odkazu pozvánky, i když jí tahle appka nerozumí.
  public static func protocolVersion(of url: URL) -> Int? {
    guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
          c.scheme == scheme, c.host == "pair" else { return nil }
    return c.queryItems?.first { $0.name == "v" }?.value.flatMap(Int.init)
  }

  public init?(url: URL) {
    guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
          c.scheme == Self.scheme, c.host == "pair" else { return nil }
    var q: [String: String] = [:]
    for item in c.queryItems ?? [] { q[item.name] = item.value }
    guard q["v"] == String(linkProtocolVersion),
          let id = q["id"].flatMap(UUID.init(uuidString:)),
          let mac = q["mac"].flatMap(UUID.init(uuidString:)),
          let name = q["n"], !name.isEmpty,
          let secret = q["s"].flatMap(LinkCrypto.fromBase64url), secret.count == 32,
          let exp = q["exp"].flatMap(TimeInterval.init) else { return nil }
    self.init(inviteID: id, macID: mac, macName: name, secret: secret, expiresAt: Date(timeIntervalSince1970: exp))
  }
}

public enum LinkCrypto {
  public static func randomBytes(_ count: Int) -> Data {
    var g = SystemRandomNumberGenerator()
    return Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &g) })
  }

  static func derive(_ secret: Data, salt: Data = Data(), info: String) -> SymmetricKey {
    HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), salt: salt, info: Data(info.utf8), outputByteCount: 32)
  }

  /// Šestimístný ověřovací kód. Zahrnuje nonce i efemérní klíče obou stran, takže odhalí cizí zařízení i podvržené klíče.
  public static func verificationCode(secret: Data, phoneNonce: Data, macNonce: Data, phoneKey: Data, macKey: Data) -> String {
    let key = derive(secret, salt: phoneNonce + macNonce + phoneKey + macKey, info: "sn-link-sas")
    let n = key.withUnsafeBytes { raw in raw.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) } } % 1_000_000
    let digits = String(format: "%06u", n)
    return digits.prefix(3) + " " + digits.suffix(3)
  }

  /// Klíč zařízení z X25519 výměny při párování, svázaný s tajemstvím z QR kódu.
  public static func deviceKey(privateKey: Curve25519.KeyAgreement.PrivateKey, peerKey: Data, secret: Data, phoneKey: Data, macKey: Data) throws -> Data {
    let peer = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peerKey)
    let shared = try privateKey.sharedSecretFromKeyAgreement(with: peer)
    let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: secret, sharedInfo: Data("sn-link-device-key".utf8) + phoneKey + macKey, outputByteCount: 32)
    return key.withUnsafeBytes { Data($0) }
  }

  /// Důkaz, že zařízení zná svůj klíč, nad výzvou od Macu.
  public static func proof(deviceKey: Data, nonce: Data, deviceID: UUID) -> Data {
    var message = nonce
    message.append(Data(deviceID.uuidString.lowercased().utf8))
    return Data(HMAC<SHA256>.authenticationCode(for: message, using: SymmetricKey(data: deviceKey)))
  }

  public static func verify(proof: Data, deviceKey: Data, nonce: Data, deviceID: UUID) -> Bool {
    var message = nonce
    message.append(Data(deviceID.uuidString.lowercased().utf8))
    return HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: message, using: SymmetricKey(data: deviceKey))
  }

  /// TLS klíč pro spárované zařízení.
  public static func devicePSK(_ deviceKey: Data) -> SymmetricKey { derive(deviceKey, info: "sn-link-device-psk") }

  public static func deviceIdentity(_ deviceID: UUID) -> String { "dev.\(deviceID.uuidString.lowercased())" }

  public static func base64url(_ data: Data) -> String {
    data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
  }

  public static func fromBase64url(_ s: String) -> Data? {
    var b = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    while b.count % 4 != 0 { b += "=" }
    return Data(base64Encoded: b)
  }

  public static func sha256(_ data: Data) -> Data { Data(SHA256.hash(data: data)) }
}
