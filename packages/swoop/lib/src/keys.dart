import 'dart:convert';

/// Helpers for the Ed25519 public key that verifies patch signatures.
///
/// The key belongs to the app developer, not to this package. Generate a
/// keypair with `scripts/keygen.sh` (in the swoop_example app), put the printed
/// hex into your app, and pass the bytes to `PatchApplier` / `verifySignature`.
class SwoopKeys {
  SwoopKeys._();

  /// Extracts the 32-byte Ed25519 seed from a PKCS#8 PEM private key
  /// (as written by `openssl genpkey -algorithm ed25519`).
  static List<int> seedFromPkcs8Pem(String pem) {
    final body = pem
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.startsWith('-----'))
        .join();
    final der = base64Decode(body);
    // PKCS#8 header for Ed25519 (OID 1.3.101.112) wrapping a 32-byte seed.
    const prefix = [
      0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, //
      0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20,
    ];
    if (der.length != 48 ||
        !Iterable.generate(16).every((i) => der[i] == prefix[i])) {
      throw FormatException(
        'expected an Ed25519 PKCS#8 key (openssl genpkey -algorithm ed25519)',
      );
    }
    return der.sublist(16);
  }

  /// Parses a 64-character hex string (32 bytes) into raw public key bytes.
  static List<int> fromHex(String hex) {
    final h = hex.toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(h)) {
      throw ArgumentError.value(
        hex,
        'hex',
        'patch public key must be 64 hex characters (32 bytes)',
      );
    }
    return [
      for (var i = 0; i < 64; i += 2)
        int.parse(h.substring(i, i + 2), radix: 16),
    ];
  }
}
