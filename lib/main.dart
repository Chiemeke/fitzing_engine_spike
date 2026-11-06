import 'dart:io';
import 'dart:typed_data';

import 'package:fitzing_patch_runtime/fitzing_patch_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import 'spike_status.dart';

const _autoApply = bool.fromEnvironment('FITZING_SPIKE_AUTO_APPLY');

/// AOT baseline title for linker AttachBytecode target.
/// entry-point + never-inline keep a real Function object in the AOT snapshot.
/// can-be-overridden forces rebindable calls (load Function.entry_point) so
/// AttachBytecode → InterpretCall is visible to live Dart call sites.
/// Do NOT create a Dart tear-off (`final f = spikeTitle`) — that aborts under
/// DART_DYNAMIC_MODULES + AOT.
@pragma('vm:entry-point')
@pragma('dyn-module:can-be-overridden')
@pragma('vm:never-inline')
String spikeTitle() => 'baseline title (AOT)';

@pragma('vm:entry-point')
@pragma('dyn-module:can-be-overridden')
@pragma('vm:never-inline')
String spikeSubtitle() => 'baseline subtitle (AOT)';

/// Instance-method AttachBytecode target (Class.method linker path).
/// Class-level entry-point so Dart_GetNonNullableType / Dart_Invoke work
/// for the native invoke-proof after AttachBytecode.
@pragma('vm:entry-point')
class SpikeInstanceAnchor {
  @pragma('vm:entry-point')
  SpikeInstanceAnchor();

  // Opaque sink — defeats TFA constant-fold of describe()'s return value.
  static int otaSink = 0;

  @pragma('vm:entry-point')
  @pragma('dyn-module:can-be-overridden')
  @pragma('vm:never-inline')
  String describe() {
    otaSink++;
    // Visible proof the AOT body ran (vs constant-fold / InterpretCall).
    // ignore: avoid_print
    print('[Spike] AOT describe() body ran sink=$otaSink');
    return 'baseline instance (AOT)';
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Retain instance method for AttachBytecode (call, don't tear off).
  final SpikeInstanceAnchor retain = SpikeInstanceAnchor();
  // ignore: unnecessary_statements
  retain.describe();
  runApp(const SpikeApp());
}

class SpikeApp extends StatelessWidget {
  const SpikeApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fitzing engine spike',
      home: const SpikeHome(),
    );
  }
}

class SpikeHome extends StatefulWidget {
  const SpikeHome({super.key});

  @override
  State<SpikeHome> createState() => _SpikeHomeState();
}

class _SpikeHomeState extends State<SpikeHome> {
  String _log = 'Ready';
  bool _busy = false;
  bool _gatePassed = false;
  String _patchedTitle = 'baseline title (AOT)';
  String _instanceDescribe = '…';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // DBC hook writes fitzing_patched_title.txt on cold start — read first.
      await _readPatchedTitle();
      if (_autoApply) {
        await _stageSample();
        await _applyStaged(); // FZBC gate in Dart; log shows APPLY OK
        await _readPatchedTitle(); // keep DBC title if present
      }
      if (mounted) {
        // Live AOT calls AFTER AttachBytecode (title file is not this proof).
        final String liveTitleFn = spikeTitle();
        final String liveSubtitleFn = spikeSubtitle();
        // Typed call → FORCE StaticCall (FUNCTION_REG + entry_point).
        // Fully dynamic dyn.describe() uses IC/dispatch and ignores Attach.
        final SpikeInstanceAnchor anchor = SpikeInstanceAnchor();
        final live = anchor.describe();
        setState(() => _instanceDescribe = live);
        print('[Spike] UI title (file) => $_patchedTitle');
        print('[Spike] live spikeTitle() => $liveTitleFn');
        print('[Spike] live spikeSubtitle() => $liveSubtitleFn');
        print('[Spike] instance describe => $live');
      }
    });
  }

  Future<void> _readPatchedTitle() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final errFile = File('${dir.path}/fitzing_dbc_error.txt');
      if (await errFile.exists()) {
        final e = (await errFile.readAsString()).trim();
        print('[Spike] DBC error detail: $e');
        if (mounted) {
          setState(() => _log = 'DBC FAILED:\n$e\n\n$_log');
        }
      }
      final file = File('${dir.path}/fitzing_patched_title.txt');
      if (await file.exists()) {
        final t = (await file.readAsString()).trim();
        if (t.isNotEmpty && mounted) {
          setState(() => _patchedTitle = t);
          print('[Spike] UI title from DBC: $t');
        }
      }
    } catch (_) {}
  }

  Future<File> _stagedFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/staged.fitzingpatch');
  }

  Future<File> _sentinelFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/patch_boot_sentinel');
  }

  Future<Uint8List?> _loadPackedBytes() async {
    try {
      final data = await rootBundle.load('assets/spike.fitzingpatch');
      return data.buffer.asUint8List();
    } catch (_) {}
    const hostPacked = '/tmp/spike.fitzingpatch';
    final packed = File(hostPacked);
    if (await packed.exists()) {
      return Uint8List.fromList(await packed.readAsBytes());
    }
    return null;
  }

  Future<void> _stageSample() async {
    setState(() => _busy = true);
    try {
      final file = await _stagedFile();
      final bytes = await _loadPackedBytes();
      if (bytes != null) {
        await file.writeAsBytes(bytes, flush: true);
        // Stage DBC3 sidecar for the Dart UI interpreter (next cold start).
        try {
          final dir = await getApplicationSupportDirectory();
          final dbcAsset = await rootBundle.load('assets/spike.fitzingdbc');
          final dbcFile = File('${dir.path}/staged.fitzingdbc');
          await dbcFile.writeAsBytes(dbcAsset.buffer.asUint8List(), flush: true);
          print('[Spike] staged DBC ${dbcAsset.lengthInBytes} bytes at ${dbcFile.path}');
          try {
            final linkAsset = await rootBundle.load('assets/spike.fitzinglink');
            final linkFile = File('${dir.path}/staged.fitzinglink');
            await linkFile.writeAsBytes(linkAsset.buffer.asUint8List(), flush: true);
            print('[Spike] staged link map at ${linkFile.path}');
          } catch (e) {
            print('[Spike] no assets/spike.fitzinglink ($e)');
          }
        } catch (e) {
          print('[Spike] no assets/spike.fitzingdbc yet ($e)');
        }
        setState(() {
          _log =
              'Staged packed patch (${bytes.length} bytes)\n'
              '→ ${file.path}\n'
              'Engine: ${SpikeStatus.engineRevision}\n'
              '${SpikeStatus.notes}';
        });
        print('[Spike] staged ${bytes.length} bytes at ${file.path}');
      } else {
        await file.writeAsBytes(
          Uint8List.fromList([...asciiBytes('FZPATCH1'), 0, 0]),
          flush: true,
        );
        setState(() {
          _log =
              'Staged placeholder (not signed).\n'
              'Pack + copy to assets/spike.fitzingpatch:\n'
              '  ./scripts/pack_spike_patch.sh ios arm64\n'
              'Engine: ${SpikeStatus.engineRevision}';
        });
      }
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _applyStaged() async {
    setState(() => _busy = true);
    try {
      final file = await _stagedFile();
      if (!await file.exists()) {
        setState(() => _log = 'No staged patch — tap Stage first');
        print('[Spike] APPLY FAILED — no staged patch');
        return;
      }

      final sentinel = await _sentinelFile();
      await sentinel.writeAsString('1', flush: true);

      final bytes = await file.readAsBytes();
      final result = await PatchApplier(
        expectedEngineRevision: SpikeStatus.engineRevision,
      ).apply(
        Uint8List.fromList(bytes),
        requirePlatform: Platform.isIOS
            ? FitzingPatchPlatform.ios
            : FitzingPatchPlatform.android,
        requireAbi: Platform.isIOS ? 'arm64' : 'arm64-v8a',
      );

      if (result.ok && result.value == Fzbc.expectedAnswer) {
        if (await sentinel.exists()) await sentinel.delete();
        _gatePassed = true;
        final msg =
            'APPLY OK — interpreted value=${result.value}\n'
            'engine=${result.engineRevision} version=${result.appVersion}\n'
            'Boot sentinel cleared.\n'
            'No JIT / no executable pages used by FZBC.';
        setState(() => _log = msg);
        final marker =
            'FITZING_SPIKE_GATE_PASS value=${result.value} '
            'engine=${result.engineRevision}';
        print(marker);
        await _writeGateMarker(marker);
      } else {
        if (await file.exists()) await file.delete();
        if (await sentinel.exists()) await sentinel.delete();
        setState(() {
          _log =
              'APPLY FAILED — ${result.error}\n'
              'Cleared staged patch + sentinel (rollback).';
        });
        final marker = 'FITZING_SPIKE_GATE_FAIL error=${result.error}';
        print(marker);
        await _writeGateMarker(marker);
      }
    } catch (e, st) {
      setState(() => _log = 'APPLY error: $e\n$st');
      final marker = 'FITZING_SPIKE_GATE_FAIL error=$e';
      print(marker);
      await _writeGateMarker(marker);
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _writeGateMarker(String line) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      await File('${dir.path}/fitzing_spike_gate.txt')
          .writeAsString('$line\n', flush: true);
    } catch (_) {}
  }

  Future<void> _clearStaged() async {
    final file = await _stagedFile();
    if (await file.exists()) await file.delete();
    final sentinel = await _sentinelFile();
    if (await sentinel.exists()) await sentinel.delete();
    final dir = await getApplicationSupportDirectory();
    for (final name in ['staged.fitzingdbc', 'fitzing_patched_title.txt']) {
      final f = File('${dir.path}/$name');
      if (await f.exists()) await f.delete();
    }
    setState(() {
      _log = 'Cleared staged patch + sentinel + DBC';
      _gatePassed = false;
      _patchedTitle = spikeTitle();
    });
  }

  @override
  Widget build(BuildContext context) {
    final proved = SpikeStatus.interpreterProvedOnDevice || _gatePassed;
    return Scaffold(
      appBar: AppBar(title: const Text('Engine spike')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              proved
                  ? 'PASS gate: interpreter on device'
                  : 'PENDING: interpreter gate',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              _patchedTitle,
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 8),
            Text(
              _instanceDescribe,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            Text('Engine revision: ${SpikeStatus.engineRevision}'),
            const SizedBox(height: 8),
            Text(SpikeStatus.notes),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: _busy ? null : _stageSample,
              child: const Text('Stage sample patch'),
            ),
            const SizedBox(height: 8),
            FilledButton.tonal(
              onPressed: _busy ? null : _applyStaged,
              child: const Text('Apply staged (FZBC)'),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: _busy ? null : _clearStaged,
              child: const Text('Clear staged patch'),
            ),
            const SizedBox(height: 24),
            Expanded(child: SingleChildScrollView(child: Text(_log))),
          ],
        ),
      ),
    );
  }
}

List<int> asciiBytes(String s) => s.codeUnits;
