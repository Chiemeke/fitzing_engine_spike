import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:swoop/swoop.dart';

/// Usage: `dart run swoop:sign_manifest --key KEY.pem manifest.json`
/// Writes `manifest.json.sig` (64 raw Ed25519 signature bytes).
Future<void> main(List<String> args) async {
  if (args.length != 3 || args[0] != '--key') {
    stderr.writeln(
      'usage: dart run swoop:sign_manifest --key <pem> <manifest.json>',
    );
    exit(64);
  }
  final seed = SwoopKeys.seedFromPkcs8Pem(
    File(args[1]).readAsStringSync(),
  );
  final keyPair = await Ed25519().newKeyPairFromSeed(seed);
  final manifest = File(args[2]).readAsBytesSync();
  final sig = await Ed25519().sign(manifest, keyPair: keyPair);
  File('${args[2]}.sig').writeAsBytesSync(sig.bytes);
}
