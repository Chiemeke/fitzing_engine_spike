import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:swoop/swoop.dart';
import 'package:test/test.dart';

/// Builds a FZPATCH1 blob with arbitrary bytecode, signed by [key].
Future<Uint8List> buildPatch(
  SimpleKeyPair key, {
  String engine = 'eng1',
  String appVersion = '1.0.0+1',
  String abi = 'arm64',
  List<int> bytecode = const [1, 2, 3, 4],
}) async {
  final b = BytesBuilder()
    ..add(ascii.encode('FZPATCH1'))
    ..add(_str(engine))
    ..add(_str(appVersion))
    ..addByte(1) // ios
    ..add(_str(abi))
    ..add(_str('stable'))
    ..add(crypto.sha256.convert(bytecode).bytes)
    ..add(
      (ByteData(
        8,
      )..setUint64(0, bytecode.length, Endian.little)).buffer.asUint8List(),
    )
    ..add(bytecode);
  final signed = b.takeBytes();
  final sig = await Ed25519().sign(signed, keyPair: key);
  return Uint8List.fromList([...signed, ...sig.bytes]);
}

List<int> _str(String s) {
  final u = utf8.encode(s);
  return [u.length & 0xff, u.length >> 8, ...u];
}

String _sha(List<int> bytes) => crypto.sha256.convert(bytes).toString();

Map<String, Object?> _entry({
  int number = 1,
  String platform = 'ios',
  String abi = 'arm64',
  String appVersion = '1.0.0+1',
  String engine = 'eng1',
  String? channel,
  String url = 'https://example.com/p.swoop',
  String sha = 'ab',
  Map<String, Object?>? dbc,
  Map<String, Object?>? link,
}) => {
  'number': number,
  'platform': platform,
  'abi': abi,
  'appVersion': appVersion,
  'engineRevision': engine,
  'channel': ?channel,
  'url': url,
  'sha256': sha,
  'dbc': ?dbc,
  'link': ?link,
};

String _manifest(List<Map<String, Object?>> patches) =>
    jsonEncode({'patches': patches});

Future<Uint8List> _sign(SimpleKeyPair key, List<int> bytes) async =>
    Uint8List.fromList((await Ed25519().sign(bytes, keyPair: key)).bytes);

/// PKCS#8 DER prefix for an Ed25519 private key (16 bytes, then the 32-byte seed).
const _pkcs8Prefix = [
  0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, //
  0x04, 0x22, 0x04, 0x20,
];

String _pem(List<int> seed) {
  final b64 = base64Encode([..._pkcs8Prefix, ...seed]);
  final lines = RegExp('.{1,64}').allMatches(b64).map((m) => m.group(0));
  return '-----BEGIN PRIVATE KEY-----\n'
      '${lines.join('\n')}\n-----END PRIVATE KEY-----\n';
}

/// Runs the package's sign_manifest executable and checks it succeeded.
Future<void> _runSign(String pemPath, String manifestPath) async {
  final r = await Process.run(Platform.resolvedExecutable, [
    'run',
    'bin/sign_manifest.dart',
    '--key',
    pemPath,
    manifestPath,
  ]);
  expect(r.exitCode, 0, reason: '${r.stderr}');
}

bool _hasOpenssl() {
  try {
    return Process.runSync('openssl', ['version']).exitCode == 0;
  } on ProcessException {
    return false;
  }
}

Future<bool> _verifies(List<int> publicKey, List<int> message, List<int> sig) =>
    Ed25519().verify(
      message,
      signature: Signature(
        sig,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );

void main() {
  group('SwoopManifest', () {
    test('select picks the highest matching number', () {
      final m = SwoopManifest.parse(
        _manifest([
          _entry(number: 1),
          _entry(number: 2),
          _entry(number: 5, platform: 'android'),
          _entry(number: 6, abi: 'x64'),
          _entry(number: 7, appVersion: '9.9.9'),
          _entry(number: 8, engine: 'other'),
          _entry(number: 9, channel: 'beta'),
        ]),
      );
      final picked = m.select(
        platform: SwoopPlatform.ios,
        abi: 'arm64',
        appVersion: '1.0.0+1',
        engineRevision: 'eng1',
      );
      expect(picked?.number, 2);
    });

    test('select honours channel, defaulting to stable', () {
      final m = SwoopManifest.parse(
        _manifest([_entry(number: 1), _entry(number: 2, channel: 'beta')]),
      );
      SwoopManifestEntry? pick(String channel) => m.select(
        platform: SwoopPlatform.ios,
        abi: 'arm64',
        appVersion: '1.0.0+1',
        engineRevision: 'eng1',
        channel: channel,
      );
      expect(pick('stable')?.number, 1);
      expect(pick('beta')?.number, 2);
      expect(pick('stable')?.channel, 'stable');
    });

    test('select returns null when nothing matches', () {
      final m = SwoopManifest.parse(_manifest([_entry()]));
      expect(
        m.select(
          platform: SwoopPlatform.ios,
          abi: 'arm64',
          appVersion: '2.0.0',
          engineRevision: 'eng1',
        ),
        isNull,
      );
    });

    test('parse throws FormatException on a missing field', () {
      final missingSha = _entry()..remove('sha256');
      expect(
        () => SwoopManifest.parse(_manifest([missingSha])),
        throwsFormatException,
      );
      expect(() => SwoopManifest.parse('{"nope":1}'), throwsFormatException);
      expect(() => SwoopManifest.parse('not json'), throwsFormatException);
    });

    test('parses dbc and link, and rejects a link without a dbc', () {
      final m = SwoopManifest.parse(
        _manifest([
          _entry(
            dbc: {'url': 'https://e.com/d', 'sha256': 'AA'},
            link: {'url': 'https://e.com/l', 'sha256': 'bb'},
          ),
        ]),
      );
      expect(m.patches.single.dbc?.sha256, 'aa');
      expect(m.patches.single.link?.url.path, '/l');
      expect(
        () => SwoopManifest.parse(
          _manifest([
            _entry(link: {'url': 'https://e.com/l', 'sha256': 'bb'}),
          ]),
        ),
        throwsFormatException,
      );
    });
  });

  group('PEM seed and sign_manifest', () {
    test('seedFromPkcs8Pem returns the last 32 bytes', () {
      final seed = List.generate(32, (i) => i);
      expect(SwoopKeys.seedFromPkcs8Pem(_pem(seed)), seed);
    });

    test('seedFromPkcs8Pem rejects a non-Ed25519-sized key', () {
      final pem =
          '-----BEGIN PRIVATE KEY-----\n'
          '${base64Encode(List.filled(32, 0))}\n'
          '-----END PRIVATE KEY-----\n';
      expect(
        () => SwoopKeys.seedFromPkcs8Pem(pem),
        throwsFormatException,
      );
    });

    test('sign_manifest writes a signature that verifies', () async {
      final dir = Directory.systemTemp.createTempSync('swoop_sign_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final seed = List.generate(32, (i) => 255 - i);
      final pem = File('${dir.path}/key.pem')..writeAsStringSync(_pem(seed));
      final manifest = File('${dir.path}/manifest.json')
        ..writeAsStringSync(_manifest([]));

      await _runSign(pem.path, manifest.path);

      final sig = File('${manifest.path}.sig').readAsBytesSync();
      expect(sig.length, 64);
      final publicKey = (await (await Ed25519().newKeyPairFromSeed(
        seed,
      )).extractPublicKey()).bytes;
      expect(
        await _verifies(publicKey, manifest.readAsBytesSync(), sig),
        isTrue,
      );
    });

    test(
      'sign_manifest output verifies with an openssl-generated key',
      () async {
        final dir = Directory.systemTemp.createTempSync('swoop_openssl_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final pemPath = '${dir.path}/key.pem';
        final gen = await Process.run('openssl', [
          'genpkey',
          '-algorithm',
          'ed25519',
          '-out',
          pemPath,
        ]);
        expect(gen.exitCode, 0, reason: '${gen.stderr}');
        final pub = await Process.run('openssl', [
          'pkey',
          '-in',
          pemPath,
          '-pubout',
          '-outform',
          'DER',
        ], stdoutEncoding: null);
        final pubDer = pub.stdout as List<int>;
        final publicKey = pubDer.sublist(pubDer.length - 32);
        final manifest = File('${dir.path}/manifest.json')
          ..writeAsStringSync(_manifest([]));

        await _runSign(pemPath, manifest.path);

        final sig = File('${manifest.path}.sig').readAsBytesSync();
        expect(
          await _verifies(publicKey, manifest.readAsBytesSync(), sig),
          isTrue,
        );
      },
      skip: _hasOpenssl() ? null : 'openssl not on PATH',
    );
  });

  group('SwoopClient.sync', () {
    late Directory tempDir;
    late SimpleKeyPair key;
    late List<int> publicKey;
    late HttpServer server;
    late Uri base;
    final routes = <String, (int, Uint8List)>{};
    final hits = <String, int>{};

    setUp(() async {
      tempDir = Directory.systemTemp.createTempSync('swoop_ota_');
      key = await Ed25519().newKeyPair();
      publicKey = (await key.extractPublicKey()).bytes;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = Uri.parse('http://127.0.0.1:${server.port}');
      routes.clear();
      hits.clear();
      server.listen((req) async {
        final path = req.uri.path;
        hits[path] = (hits[path] ?? 0) + 1;
        final r = routes[path];
        req.response.statusCode = r?.$1 ?? HttpStatus.notFound;
        if (r != null) req.response.add(r.$2);
        await req.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
      tempDir.deleteSync(recursive: true);
    });

    Directory stage() => Directory('${tempDir.path}/staged');
    String stagePath(String name) => '${stage().path}/$name';

    SwoopClient client({List<int>? keyBytes}) => SwoopClient(
      manifestUrl: base.resolve('/manifest.json'),
      publicKey: keyBytes ?? publicKey,
      engineRevision: 'eng1',
      appVersion: '1.0.0+1',
      platform: SwoopPlatform.ios,
      abi: 'arm64',
      stagingDir: stage(),
    );

    /// Serves [bytes] at [path]; returns the url and sha256 a manifest needs.
    Map<String, Object?> serveAt(String path, List<int> bytes, {String? sha}) {
      routes[path] = (200, Uint8List.fromList(bytes));
      return {
        'url': base.resolve(path).toString(),
        'sha256': sha ?? _sha(bytes),
      };
    }

    /// Serves a manifest of [entries] and its `.sig`, signed by [signer].
    Future<void> publish(
      List<Map<String, Object?>> entries, {
      SimpleKeyPair? signer,
    }) async {
      final bytes = utf8.encode(_manifest(entries));
      routes['/manifest.json'] = (200, Uint8List.fromList(bytes));
      routes['/manifest.json.sig'] = (200, await _sign(signer ?? key, bytes));
    }

    Map<String, Object?> patchEntry(
      Map<String, Object?> patch, {
      Map<String, Object?>? dbc,
      Map<String, Object?>? link,
    }) => _entry(
      number: 3,
      url: patch['url'] as String,
      sha: patch['sha256'] as String,
      dbc: dbc,
      link: link,
    );

    void stageFiles(Map<String, List<int>> files) {
      stage().createSync(recursive: true);
      files.forEach((name, bytes) {
        File(stagePath(name)).writeAsBytesSync(bytes);
      });
    }

    bool exists(String name) => File(stagePath(name)).existsSync();

    List<int> read(String name) => File(stagePath(name)).readAsBytesSync();

    const all = {
      SwoopClient.patchFileName: [9, 9, 9],
      SwoopClient.dbcFileName: [8, 8, 8],
      SwoopClient.linkFileName: [7, 7, 7],
    };

    test('stages the patch alone and returns it', () async {
      final patch = await buildPatch(key);
      await publish([patchEntry(serveAt('/p3.swoop', patch))]);
      final out = await client().sync();
      expect(out?.path, stagePath(SwoopClient.patchFileName));
      expect(read(SwoopClient.patchFileName), patch);
      expect(stage().listSync().length, 1, reason: 'no .tmp left behind');
    });

    test('stages patch, dbc and link under the engine file names', () async {
      final patch = await buildPatch(key);
      final dbc = utf8.encode('dbc-bytes');
      final link = utf8.encode('link-bytes');
      await publish([
        patchEntry(
          serveAt('/p3.swoop', patch),
          dbc: serveAt('/d.swoopbc', dbc),
          link: serveAt('/l.swooplink', link),
        ),
      ]);
      await client().sync();
      expect(read(SwoopClient.patchFileName), patch);
      expect(read(SwoopClient.dbcFileName), dbc);
      expect(read(SwoopClient.linkFileName), link);
      expect(stage().listSync().length, 3);
    });

    test('entry without dbc deletes stale dbc and link', () async {
      stageFiles(all);
      final patch = await buildPatch(key);
      await publish([patchEntry(serveAt('/p3.swoop', patch))]);
      await client().sync();
      expect(read(SwoopClient.patchFileName), patch);
      expect(exists(SwoopClient.dbcFileName), isFalse);
      expect(exists(SwoopClient.linkFileName), isFalse);
    });

    test('dbc without link deletes stale link', () async {
      stageFiles(all);
      final patch = await buildPatch(key);
      final dbc = utf8.encode('new-dbc');
      await publish([
        patchEntry(
          serveAt('/p3.swoop', patch),
          dbc: serveAt('/d.swoopbc', dbc),
        ),
      ]);
      await client().sync();
      expect(read(SwoopClient.dbcFileName), dbc);
      expect(exists(SwoopClient.linkFileName), isFalse);
    });

    test('no matching entry deletes all three (rollback)', () async {
      stageFiles(all);
      await publish([]);
      expect(await client().sync(), isNull);
      expect(exists(SwoopClient.patchFileName), isFalse);
      expect(exists(SwoopClient.dbcFileName), isFalse);
      expect(exists(SwoopClient.linkFileName), isFalse);
    });

    test(
      'wrong dbc sha throws and all three existing files are unchanged',
      () async {
        stageFiles(all);
        final patch = await buildPatch(key);
        await publish([
          patchEntry(
            serveAt('/p3.swoop', patch),
            dbc: serveAt('/d.swoopbc', [1, 2, 3], sha: _sha([0, 0])),
            link: serveAt('/l.swooplink', [4, 5]),
          ),
        ]);
        await expectLater(client().sync(), throwsStateError);
        for (final name in all.keys) {
          expect(read(name), all[name], reason: name);
        }
        expect(stage().listSync().length, 3);
      },
    );

    test('manifest signed by another key throws and touches nothing', () async {
      stageFiles(all);
      final patch = await buildPatch(key);
      await publish([
        patchEntry(serveAt('/p3.swoop', patch)),
      ], signer: await Ed25519().newKeyPair());
      await expectLater(client().sync(), throwsStateError);
      for (final name in all.keys) {
        expect(read(name), all[name], reason: name);
      }
    });

    test('manifest changed after signing throws and touches nothing', () async {
      stageFiles(all);
      final patch = await buildPatch(key);
      await publish([patchEntry(serveAt('/p3.swoop', patch))]);
      routes['/manifest.json'] = (
        200,
        Uint8List.fromList(utf8.encode(_manifest([]))),
      );
      await expectLater(client().sync(), throwsStateError);
      for (final name in all.keys) {
        expect(read(name), all[name], reason: name);
      }
    });

    test('missing manifest .sig throws and touches nothing', () async {
      stageFiles(all);
      final patch = await buildPatch(key);
      await publish([patchEntry(serveAt('/p3.swoop', patch))]);
      routes.remove('/manifest.json.sig');
      await expectLater(client().sync(), throwsA(isA<HttpException>()));
      for (final name in all.keys) {
        expect(read(name), all[name], reason: name);
      }
    });

    test('second sync with the same shas does not re-download', () async {
      final patch = await buildPatch(key);
      final dbc = utf8.encode('dbc-bytes');
      final link = utf8.encode('link-bytes');
      await publish([
        patchEntry(
          serveAt('/p3.swoop', patch),
          dbc: serveAt('/d.swoopbc', dbc),
          link: serveAt('/l.swooplink', link),
        ),
      ]);
      await client().sync();
      await client().sync();
      expect(hits['/p3.swoop'], 1);
      expect(hits['/d.swoopbc'], 1);
      expect(hits['/l.swooplink'], 1);
      expect(hits['/manifest.json'], 2);
    });

    test('manifest 500 throws and keeps the existing patch', () async {
      stageFiles(all);
      routes['/manifest.json'] = (500, Uint8List(0));
      await expectLater(client().sync(), throwsA(isA<HttpException>()));
      expect(read(SwoopClient.patchFileName), [9, 9, 9]);
    });

    test('wrong patch sha256 throws and keeps existing files', () async {
      stageFiles(all);
      final patch = await buildPatch(key);
      await publish([
        patchEntry(serveAt('/p3.swoop', patch, sha: _sha([0, 0]))),
      ]);
      await expectLater(client().sync(), throwsStateError);
      for (final name in all.keys) {
        expect(read(name), all[name], reason: name);
      }
    });

    test(
      'patch signed by another key throws and keeps existing files',
      () async {
        stageFiles(all);
        final other = await Ed25519().newKeyPair();
        await publish([
          patchEntry(serveAt('/p3.swoop', await buildPatch(other))),
        ]);
        await expectLater(client().sync(), throwsStateError);
        for (final name in all.keys) {
          expect(read(name), all[name], reason: name);
        }
      },
    );

    test('patch for another appVersion or engine is rejected', () async {
      stageFiles(all);
      for (final patch in [
        await buildPatch(key, appVersion: '2.0.0+1'),
        await buildPatch(key, engine: 'eng2'),
      ]) {
        await publish([patchEntry(serveAt('/p3.swoop', patch))]);
        await expectLater(client().sync(), throwsStateError);
        expect(read(SwoopClient.patchFileName), [9, 9, 9]);
      }
    });
  });
}
