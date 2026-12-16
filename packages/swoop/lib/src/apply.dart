import 'dart:typed_data';

import 'fzbc.dart';
import 'fzpatch.dart';

/// Result of verifying + interpreting a staged `.swoop`.
class PatchApplyResult {
  const PatchApplyResult({
    required this.ok,
    this.value,
    this.engineRevision,
    this.appVersion,
    this.error,
  });

  final bool ok;
  final int? value;
  final String? engineRevision;
  final String? appVersion;
  final String? error;
}

/// Verify signature and run FZBC from a staged patch blob.
///
/// This is the JIT-free apply path used by the engine spike. It does **not**
/// replace the Flutter AOT isolate — that requires the custom engine fork.
/// It proves downloaded bytecode can execute inside the store-signed
/// interpreter without allocating executable pages.
class PatchApplier {
  PatchApplier({required this.expectedEngineRevision, required this.publicKey});

  final String expectedEngineRevision;
  final List<int> publicKey;

  /// Parses and checks engine/platform/abi and the signature. Throws on failure.
  Future<SwoopPatch> verify(
    Uint8List bytes, {
    SwoopPlatform? requirePlatform,
    String? requireAbi,
  }) async {
    final patch = SwoopPatch.parse(bytes);
    if (patch.engineRevision != expectedEngineRevision) {
      throw StateError(
        'engine mismatch: patch=${patch.engineRevision} expected=$expectedEngineRevision',
      );
    }
    if (requirePlatform != null && patch.platform != requirePlatform) {
      throw StateError('platform mismatch: ${patch.platform}');
    }
    if (requireAbi != null && patch.abi != requireAbi) {
      throw StateError('abi mismatch: ${patch.abi}');
    }
    await patch.verifySignature(publicKey: publicKey);
    return patch;
  }

  Future<PatchApplyResult> apply(
    Uint8List patchBytes, {
    SwoopPlatform? requirePlatform,
    String? requireAbi,
  }) async {
    try {
      final patch = await verify(
        patchBytes,
        requirePlatform: requirePlatform,
        requireAbi: requireAbi,
      );
      final program = Fzbc.parse(patch.bytecode);
      final value = Fzbc.run(program);
      return PatchApplyResult(
        ok: true,
        value: value,
        engineRevision: patch.engineRevision,
        appVersion: patch.appVersion,
      );
    } catch (e) {
      return PatchApplyResult(ok: false, error: e.toString());
    }
  }
}
