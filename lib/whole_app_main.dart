// Compiled host for the whole-app bytecode experiment.
//
// With no staged bytecode this runs the compiled app. When the engine has
// loaded staged bytecode, its entry point registers here before main() runs,
// and main() hands over to it.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

void Function()? _patchedMain;

@pragma('vm:entry-point')
@pragma('dyn-module:callable')
void fitzingRegisterPatchedMain(void Function() entry) {
  _patchedMain = entry;
}

@pragma('vm:entry-point')
@pragma('dyn-module:callable')
void wholeAppLog(String message) => stderr.writeln(message);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final patched = _patchedMain;
  if (patched != null) {
    wholeAppLog('[WholeApp] handing over to bytecode app');
    patched();
    return;
  }
  wholeAppLog('[WholeApp] running compiled app');
  await _stageBytecode();
  runApp(
    const MaterialApp(
      home: Scaffold(body: Center(child: Text('Compiled host'))),
    ),
  );
}

Future<void> _stageBytecode() async {
  final dir = await getApplicationSupportDirectory();
  final data = await rootBundle.load('assets/whole_app.fitzingdbc');
  await File('${dir.path}/staged.fitzingdbc').writeAsBytes(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
    flush: true,
  );
  wholeAppLog('[WholeApp] staged ${data.lengthInBytes} bytes for next cold start');
}
