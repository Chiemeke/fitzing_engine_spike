import 'dart:typed_data';

import 'fzbc.dart';
import 'fzpatch.dart';
import 'keys.dart';

/// Result of verifying + interpreting a staged `.fitzingpatch`.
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
  PatchApplier({
    this.expectedEngineRevision =
        '425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb',
    List<int>? publicKey,
  }) : publicKey = publicKey ?? FitzingPatchKeys.publicKeyBytes;

  final String expectedEngineRevision;
  final List<int> publicKey;

  Future<PatchApplyResult> apply(
    Uint8List patchBytes, {
    FitzingPatchPlatform? requirePlatform,
    String? requireAbi,
  }) async {
    try {
      final patch = FitzingPatch.parse(patchBytes);
      if (patch.engineRevision != expectedEngineRevision) {
        return PatchApplyResult(
          ok: false,
          error:
              'engine mismatch: patch=${patch.engineRevision} expected=$expectedEngineRevision',
        );
      }
      if (requirePlatform != null && patch.platform != requirePlatform) {
        return PatchApplyResult(
          ok: false,
          error: 'platform mismatch: ${patch.platform}',
        );
      }
      if (requireAbi != null && patch.abi != requireAbi) {
        return PatchApplyResult(
          ok: false,
          error: 'abi mismatch: ${patch.abi}',
        );
      }

      await patch.verifySignature(publicKey: publicKey);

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
