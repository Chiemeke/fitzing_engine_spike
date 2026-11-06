import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';

import 'keys.dart';

/// Binary `.fitzingpatch` (FZPATCH1) — matches Nest `fitzing-patch-format.ts`.
class FitzingPatch {
  static final magic = ascii.encode('FZPATCH1');

  FitzingPatch({
    required this.engineRevision,
    required this.appVersion,
    required this.platform,
    required this.abi,
    required this.channel,
    required this.bytecodeSha256,
    required this.bytecode,
    required this.signature,
    required this.signedBytes,
  });

  final String engineRevision;
  final String appVersion;
  final FitzingPatchPlatform platform;
  final String abi;
  final String channel;
  final Uint8List bytecodeSha256;
  final Uint8List bytecode;
  final Uint8List signature;

  /// Bytes covered by ed25519: magic … bytecode (excludes signature).
  final Uint8List signedBytes;

  static FitzingPatch parse(Uint8List buffer) {
    if (buffer.length < 8) {
      throw FormatException('Patch too small');
    }
    for (var i = 0; i < 8; i++) {
      if (buffer[i] != magic[i]) {
        throw FormatException('Invalid patch magic; expected FZPATCH1');
      }
    }

    var o = 8;
    final engine = _readString(buffer, o);
    o = engine.next;
    final version = _readString(buffer, o);
    o = version.next;
    if (o >= buffer.length) {
      throw FormatException('Truncated before platform');
    }
    final platformByte = buffer[o++];
    final platform = switch (platformByte) {
      1 => FitzingPatchPlatform.ios,
      2 => FitzingPatchPlatform.android,
      _ => throw FormatException('Unknown platform byte $platformByte'),
    };
    final abi = _readString(buffer, o);
    o = abi.next;
    final channel = _readString(buffer, o);
    o = channel.next;
    if (o + 32 + 8 > buffer.length) {
      throw FormatException('Truncated before bytecode');
    }
    final sha = Uint8List.sublistView(buffer, o, o + 32);
    o += 32;
    final bd = ByteData.sublistView(buffer);
    final bytecodeLen = bd.getUint64(o, Endian.little);
    o += 8;
    if (o + bytecodeLen + 64 > buffer.length) {
      throw FormatException('Truncated in bytecode or signature');
    }
    final bytecode = Uint8List.sublistView(buffer, o, o + bytecodeLen);
    o += bytecodeLen;
    final signature = Uint8List.sublistView(buffer, o, o + 64);
    final signedBytes = Uint8List.sublistView(buffer, 0, o);

    final actual = Uint8List.fromList(crypto.sha256.convert(bytecode).bytes);
    for (var i = 0; i < 32; i++) {
      if (actual[i] != sha[i]) {
        throw FormatException('Bytecode sha256 does not match header');
      }
    }

    return FitzingPatch(
      engineRevision: engine.value,
      appVersion: version.value,
      platform: platform,
      abi: abi.value,
      channel: channel.value.isEmpty ? 'stable' : channel.value,
      bytecodeSha256: Uint8List.fromList(sha),
      bytecode: Uint8List.fromList(bytecode),
      signature: Uint8List.fromList(signature),
      signedBytes: Uint8List.fromList(signedBytes),
    );
  }

  Future<void> verifySignature({List<int>? publicKey}) async {
    final keyBytes = publicKey ?? FitzingPatchKeys.publicKeyBytes;
    final algo = Ed25519();
    final key = SimplePublicKey(keyBytes, type: KeyPairType.ed25519);
    final ok = await algo.verify(
      signedBytes,
      signature: Signature(signature, publicKey: key),
    );
    if (!ok) {
      throw StateError('Ed25519 signature verification failed');
    }
  }

  static ({String value, int next}) _readString(Uint8List buffer, int offset) {
    if (offset + 2 > buffer.length) {
      throw FormatException('Truncated string length');
    }
    final bd = ByteData.sublistView(buffer);
    final length = bd.getUint16(offset, Endian.little);
    final start = offset + 2;
    final end = start + length;
    if (end > buffer.length) {
      throw FormatException('Truncated string');
    }
    return (
      value: utf8.decode(buffer.sublist(start, end)),
      next: end,
    );
  }
}

enum FitzingPatchPlatform { ios, android }
