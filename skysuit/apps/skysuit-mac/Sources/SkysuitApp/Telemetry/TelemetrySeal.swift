import CryptoKit
import Foundation

/// Sealed body for POST /api/telemetry — `x25519-hkdf-sha256-chacha20poly1305`.
///
/// Mirrors the server side (`djots/artzi/apps/skysuit-web/telemetry-seal.mjs`):
///   1. ephemeral X25519 key pair; shared = X25519(eph_priv, server_pub)
///   2. key = HKDF-SHA256(shared, salt = eph_pub || server_pub,
///                        info = "skysuit-telemetry-seal-v1")
///   3. ct = ChaCha20-Poly1305(key, nonce(12), plaintext, AAD = info) with the tag appended
///   4. envelope JSON: { v: 1, sealed: { alg, epk, nonce, ct } }, base64url fields.
enum TelemetrySeal {
  static let alg = "x25519-hkdf-sha256-chacha20poly1305"
  static let context = "skysuit-telemetry-seal-v1"
  /// skysuit.artzi.ai telemetry seal public key (X25519 raw 32 bytes, base64url).
  static let serverPublicKey = "G3wTyAYe9v2RKREiyjiAweFHO9tTFmCpC9AdVAS9ZW0"

  struct Sealed: Codable, Equatable {
    let alg: String
    let epk: String
    let nonce: String
    let ct: String
  }

  struct Envelope: Codable, Equatable {
    let v: Int
    let sealed: Sealed
  }

  enum SealError: Error {
    case badPublicKey
    case badNonce
    case badEnvelope
  }

  static func base64url(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  static func data(base64url text: String) -> Data? {
    var s = text.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
    let pad = (4 - s.count % 4) % 4
    if pad > 0 { s += String(repeating: "=", count: pad) }
    return Data(base64Encoded: s)
  }

  private static func deriveKey(
    shared: SharedSecret, epkRaw: Data, serverPubRaw: Data
  ) -> SymmetricKey {
    let sharedData = shared.withUnsafeBytes { Data($0) }
    return HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: sharedData),
      salt: epkRaw + serverPubRaw,
      info: Data(context.utf8),
      outputByteCount: 32)
  }

  /// Seal `plaintext` (the v1 telemetry payload JSON) into the sealed envelope JSON.
  static func seal(
    _ plaintext: Data,
    publicKey: String = serverPublicKey,
    ephemeral: Curve25519.KeyAgreement.PrivateKey = Curve25519.KeyAgreement.PrivateKey(),
    nonce: Data? = nil
  ) throws -> Data {
    guard let serverPubRaw = data(base64url: publicKey), serverPubRaw.count == 32 else {
      throw SealError.badPublicKey
    }
    let serverPub = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: serverPubRaw)
    let epkRaw = ephemeral.publicKey.rawRepresentation
    let shared = try ephemeral.sharedSecretFromKeyAgreement(with: serverPub)
    let key = deriveKey(shared: shared, epkRaw: epkRaw, serverPubRaw: serverPubRaw)
    let nonceData = nonce ?? Data((0..<12).map { _ in UInt8.random(in: 0...255) })
    guard nonceData.count == 12 else { throw SealError.badNonce }
    let box = try ChaChaPoly.seal(
      plaintext, using: key, nonce: try ChaChaPoly.Nonce(data: nonceData),
      authenticating: Data(context.utf8))
    let ct = box.ciphertext + box.tag
    let envelope = Envelope(
      v: 1,
      sealed: Sealed(
        alg: alg, epk: base64url(epkRaw), nonce: base64url(nonceData), ct: base64url(ct)))
    return try JSONEncoder().encode(envelope)
  }

  /// Open a sealed envelope with the server's private key (base64url raw 32 bytes).
  /// Exists so the test can prove the round trip; the Mac app only seals.
  static func open(_ envelopeJSON: Data, privateKey: String) throws -> Data {
    guard let envelope = try? JSONDecoder().decode(Envelope.self, from: envelopeJSON),
      envelope.v == 1, envelope.sealed.alg == alg,
      let privRaw = data(base64url: privateKey), privRaw.count == 32,
      let epkRaw = data(base64url: envelope.sealed.epk), epkRaw.count == 32,
      let nonceData = data(base64url: envelope.sealed.nonce), nonceData.count == 12,
      let ct = data(base64url: envelope.sealed.ct), ct.count >= 17
    else { throw SealError.badEnvelope }
    let priv = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: privRaw)
    let serverPubRaw = priv.publicKey.rawRepresentation
    let epk = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: epkRaw)
    let shared = try priv.sharedSecretFromKeyAgreement(with: epk)
    let key = deriveKey(shared: shared, epkRaw: epkRaw, serverPubRaw: serverPubRaw)
    let box = try ChaChaPoly.SealedBox(
      nonce: try ChaChaPoly.Nonce(data: nonceData),
      ciphertext: ct.prefix(ct.count - 16), tag: ct.suffix(16))
    return try ChaChaPoly.open(box, using: key, authenticating: Data(context.utf8))
  }
}
