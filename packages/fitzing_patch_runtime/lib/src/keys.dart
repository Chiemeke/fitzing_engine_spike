/// Ed25519 public key baked into store binaries for patch verify.
///
/// Corresponds to the local pack key at `~/.fitzing/patch_ed25519.pem`
/// (public half only — the private key never ships in the app).
/// Override at build time with `--dart-define=FITZING_PATCH_PUBKEY_HEX=...`.
class FitzingPatchKeys {
  FitzingPatchKeys._();

  static const _defaultHex =
      'fa6f0bb542dfd0b5948871562b0112838718f162305564ba84e337e3c4ef254e';

  static const hex = String.fromEnvironment(
    'FITZING_PATCH_PUBKEY_HEX',
    defaultValue: _defaultHex,
  );

  static List<int> get publicKeyBytes {
    final h = hex.toLowerCase();
    if (h.length != 64) {
      throw StateError('FITZING_PATCH_PUBKEY_HEX must be 32 bytes (64 hex chars)');
    }
    final out = List<int>.filled(32, 0);
    for (var i = 0; i < 32; i++) {
      out[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }
}
