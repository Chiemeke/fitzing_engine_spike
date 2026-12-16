import 'dart:io';
import 'dart:typed_data';

import 'package:swoop/swoop.dart';
import 'package:test/test.dart';

void main() {
  test('applies packed /tmp/spike.swoop when present', () async {
    final file = File('/tmp/spike.swoop');
    if (!file.existsSync()) {
      // Pack with scripts/pack_spike_patch.sh before expecting this.
      markTestSkipped('no /tmp/spike.swoop');
      return;
    }
    final result =
        await PatchApplier(
          expectedEngineRevision: '425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb',
          publicKey: SwoopKeys.fromHex(
            'fa6f0bb542dfd0b5948871562b0112838718f162305564ba84e337e3c4ef254e',
          ),
        ).apply(
          Uint8List.fromList(file.readAsBytesSync()),
          requirePlatform: SwoopPlatform.ios,
          requireAbi: 'arm64',
        );
    expect(result.ok, isTrue, reason: result.error);
    expect(result.value, Fzbc.expectedAnswer);
  });
}
