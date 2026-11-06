import 'dart:io';
import 'dart:typed_data';

import 'package:fitzing_patch_runtime/fitzing_patch_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('applies packed /tmp/spike.fitzingpatch when present', () async {
    final file = File('/tmp/spike.fitzingpatch');
    if (!file.existsSync()) {
      // Pack with scripts/pack_spike_patch.sh before expecting this.
      markTestSkipped('no /tmp/spike.fitzingpatch');
      return;
    }
    final result = await PatchApplier().apply(
      Uint8List.fromList(file.readAsBytesSync()),
      requirePlatform: FitzingPatchPlatform.ios,
      requireAbi: 'arm64',
    );
    expect(result.ok, isTrue, reason: result.error);
    expect(result.value, Fzbc.expectedAnswer);
  });
}
