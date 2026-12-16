#!/usr/bin/env dart
// Download active iOS spike patch from Nest and apply FZBC (host e2e).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:swoop/swoop.dart';

Future<void> main(List<String> args) async {
  final base = args.isNotEmpty ? args.first : 'http://127.0.0.1:3000';
  const engineRevision = '425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb';
  const publicKeyHex =
      'fa6f0bb542dfd0b5948871562b0112838718f162305564ba84e337e3c4ef254e';
  final uri = Uri.parse('$base/app/patches/check').replace(queryParameters: {
    'platform': 'ios',
    'appVersion': '1.0.0+1',
    'engineRevision': engineRevision,
    'abi': 'arm64',
    'channel': 'stable',
    'installId': 'host-e2e-${DateTime.now().millisecondsSinceEpoch}',
  });

  final client = HttpClient();
  try {
    final req = await client.getUrl(uri);
    final res = await req.close();
    final body = await res.transform(utf8.decoder).join();
    if (res.statusCode != 200) {
      stderr.writeln('check failed ${res.statusCode} $body');
      exit(1);
    }
    final map = jsonDecode(body) as Map<String, dynamic>;
    final patch = map['patch'];
    if (patch == null) {
      stderr.writeln('no patch advertised');
      exit(2);
    }
    final p = Map<String, dynamic>.from(patch as Map);
    final url = p['downloadUrl'] as String;
    final expectedSha = (p['sha256'] as String).toLowerCase();

    final dreq = await client.getUrl(Uri.parse(url));
    final dres = await dreq.close();
    final builder = BytesBuilder(copy: false);
    await for (final chunk in dres) {
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (dres.statusCode != 200) {
      stderr.writeln('download failed ${dres.statusCode}');
      exit(3);
    }

    final apply = await PatchApplier(
      expectedEngineRevision: engineRevision,
      publicKey: SwoopKeys.fromHex(publicKeyHex),
    ).apply(
      Uint8List.fromList(bytes),
      requirePlatform: SwoopPlatform.ios,
      requireAbi: 'arm64',
    );
    if (!apply.ok || apply.value != Fzbc.expectedAnswer) {
      stderr.writeln('APPLY_FAIL ${apply.error}');
      exit(4);
    }
    stdout.writeln(
      'SWOOP_E2E_HOST_PASS id=${p['id']} value=${apply.value} '
      'bytes=${bytes.length} sha=$expectedSha',
    );
  } finally {
    client.close(force: true);
  }
}
