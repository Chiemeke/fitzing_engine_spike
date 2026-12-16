import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'apply.dart';
import 'fzpatch.dart';

/// A sidecar file (DBC bytecode or link map) listed in a manifest entry.
class SwoopManifestFile {
  SwoopManifestFile({required this.url, required this.sha256});

  final Uri url;

  /// Lowercase hex sha256 of the whole file.
  final String sha256;
}

/// One patch listed in a manifest.
class SwoopManifestEntry {
  SwoopManifestEntry({
    required this.number,
    required this.platform,
    required this.abi,
    required this.appVersion,
    required this.engineRevision,
    required this.channel,
    required this.url,
    required this.sha256,
    this.dbc,
    this.link,
  });

  final int number;
  final SwoopPlatform platform;
  final String abi;
  final String appVersion;
  final String engineRevision;
  final String channel;
  final Uri url;

  /// Lowercase hex sha256 of the whole `.swoop` file.
  final String sha256;

  /// Optional `.swoopbc` UI bytecode. Null when the entry has none.
  final SwoopManifestFile? dbc;

  /// Optional `.swooplink` map. Only allowed alongside [dbc].
  final SwoopManifestFile? link;

  static SwoopManifestEntry _fromJson(Object? json) {
    if (json is! Map) throw FormatException('patch entry must be an object');
    String str(String key) {
      final v = json[key];
      if (v is! String || v.isEmpty) throw FormatException('missing "$key"');
      return v;
    }

    final number = json['number'];
    if (number is! int) throw FormatException('missing "number"');
    final channel = json['channel'] ?? 'stable';
    if (channel is! String) throw FormatException('"channel" must be a string');
    final dbc = json['dbc'] == null ? null : _file(json['dbc'], 'dbc');
    final link = json['link'] == null ? null : _file(json['link'], 'link');
    if (link != null && dbc == null) {
      throw FormatException('"link" needs a "dbc"');
    }
    return SwoopManifestEntry(
      number: number,
      platform: switch (str('platform')) {
        'ios' => SwoopPlatform.ios,
        'android' => SwoopPlatform.android,
        final other => throw FormatException('unknown platform "$other"'),
      },
      abi: str('abi'),
      appVersion: str('appVersion'),
      engineRevision: str('engineRevision'),
      channel: channel,
      url: Uri.parse(str('url')),
      sha256: str('sha256').toLowerCase(),
      dbc: dbc,
      link: link,
    );
  }

  static SwoopManifestFile _file(Object? json, String key) {
    if (json is! Map) throw FormatException('"$key" must be an object');
    final url = json['url'];
    final sha = json['sha256'];
    if (url is! String || url.isEmpty) {
      throw FormatException('missing "$key.url"');
    }
    if (sha is! String || sha.isEmpty) {
      throw FormatException('missing "$key.sha256"');
    }
    return SwoopManifestFile(url: Uri.parse(url), sha256: sha.toLowerCase());
  }
}

/// Parsed `manifest.json`: `{"patches":[{...SwoopManifestEntry fields...}]}`.
class SwoopManifest {
  SwoopManifest(this.patches);

  final List<SwoopManifestEntry> patches;

  static SwoopManifest parse(String json) {
    final decoded = jsonDecode(json);
    if (decoded is! Map || decoded['patches'] is! List) {
      throw FormatException('manifest needs a "patches" list');
    }
    return SwoopManifest([
      for (final p in decoded['patches'] as List)
        SwoopManifestEntry._fromJson(p),
    ]);
  }

  /// Highest-numbered entry matching the device, or null.
  SwoopManifestEntry? select({
    required SwoopPlatform platform,
    required String abi,
    required String appVersion,
    required String engineRevision,
    String channel = 'stable',
  }) {
    SwoopManifestEntry? best;
    for (final e in patches) {
      if (e.platform != platform ||
          e.abi != abi ||
          e.appVersion != appVersion ||
          e.engineRevision != engineRevision ||
          e.channel != channel) {
        continue;
      }
      if (best == null || e.number > best.number) best = e;
    }
    return best;
  }
}

/// Syncs one patch set from a static manifest the developer hosts. The manifest must be signed: `<manifestUrl>.sig` holds the 64-byte Ed25519 signature over the exact manifest bytes. Use a fixed URL such as GitHub's `releases/latest/download/manifest.json` (no API calls, so no rate limit).
class SwoopClient {
  SwoopClient({
    required this.manifestUrl,
    required this.publicKey,
    required this.engineRevision,
    required this.appVersion,
    required this.platform,
    required this.abi,
    this.channel = 'stable',
    required this.stagingDir,
    HttpClient? httpClient,
  }) : _http = httpClient ?? HttpClient();

  /// Names the custom engine reads at cold start.
  static const patchFileName = 'staged.swoop';
  static const dbcFileName = 'staged.swoopbc';
  static const linkFileName = 'staged.swooplink';

  final Uri manifestUrl;
  final List<int> publicKey;
  final String engineRevision;
  final String appVersion;
  final SwoopPlatform platform;
  final String abi;
  final String channel;
  final Directory stagingDir;
  final HttpClient _http;

  /// Returns the staged patch if one is current, or null if the manifest has none (and deletes all staged files). Throws on network, signature or verification failure and leaves the staged files untouched.
  Future<File?> sync() async {
    final manifestBytes = await _get(manifestUrl);
    final sig = await _get(
      manifestUrl.replace(path: '${manifestUrl.path}.sig'),
    );
    if (sig.length != 64) throw StateError('manifest .sig must be 64 bytes');
    final signed = await Ed25519().verify(
      manifestBytes,
      signature: Signature(
        sig,
        publicKey: SimplePublicKey(publicKey, type: KeyPairType.ed25519),
      ),
    );
    if (!signed) throw StateError('manifest signature verification failed');

    final manifest = SwoopManifest.parse(utf8.decode(manifestBytes));
    final entry = manifest.select(
      platform: platform,
      abi: abi,
      appVersion: appVersion,
      engineRevision: engineRevision,
      channel: channel,
    );
    if (entry == null) {
      for (final name in [patchFileName, dbcFileName, linkFileName]) {
        _delete(name);
      }
      return null;
    }

    // Download and verify everything before the write phase touches disk.
    final patchBytes = await _fetchUnlessStaged(
      patchFileName,
      entry.url,
      entry.sha256,
    );
    if (patchBytes != null) {
      final patch = await PatchApplier(
        expectedEngineRevision: engineRevision,
        publicKey: publicKey,
      ).verify(patchBytes, requirePlatform: platform, requireAbi: abi);
      if (patch.appVersion != appVersion) {
        throw StateError('appVersion mismatch: ${patch.appVersion}');
      }
    }
    final dbc = entry.dbc;
    final dbcBytes = dbc == null
        ? null
        : await _fetchUnlessStaged(dbcFileName, dbc.url, dbc.sha256);
    final link = entry.link;
    final linkBytes = link == null
        ? null
        : await _fetchUnlessStaged(linkFileName, link.url, link.sha256);

    // Write phase: stale sidecars go first, then the new files via tmp + rename.
    stagingDir.createSync(recursive: true);
    if (dbc == null) _delete(dbcFileName);
    if (link == null) _delete(linkFileName);
    await _write(patchFileName, patchBytes);
    await _write(dbcFileName, dbcBytes);
    await _write(linkFileName, linkBytes);
    return File('${stagingDir.path}/$patchFileName');
  }

  /// Returns the downloaded bytes, or null when the staged copy already has [sha256].
  Future<Uint8List?> _fetchUnlessStaged(
    String name,
    Uri url,
    String sha256,
  ) async {
    final current = File('${stagingDir.path}/$name');
    if (current.existsSync() &&
        _sha256Hex(current.readAsBytesSync()) == sha256) {
      return null;
    }
    final bytes = await _get(url);
    if (_sha256Hex(bytes) != sha256) {
      throw StateError('sha256 mismatch for $url');
    }
    return bytes;
  }

  Future<void> _write(String name, Uint8List? bytes) async {
    if (bytes == null) return;
    final file = File('${stagingDir.path}/$name');
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(file.path);
  }

  void _delete(String name) {
    final file = File('${stagingDir.path}/$name');
    if (file.existsSync()) file.deleteSync();
  }

  Future<Uint8List> _get(Uri url) async {
    final res = await (await _http.getUrl(url)).close();
    if (res.statusCode != HttpStatus.ok) {
      await res.drain<void>();
      throw HttpException('GET $url returned ${res.statusCode}', uri: url);
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in res) {
      builder.add(chunk);
    }
    return builder.takeBytes();
  }

  static String _sha256Hex(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString();
}
