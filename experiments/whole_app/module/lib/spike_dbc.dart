// Bytecode side: a complete replacement app with its own widgets and state.
import 'dart:async';

import 'package:fitzing_engine_spike/whole_app_main.dart';
import 'package:flutter/material.dart';

class PatchedCounter extends StatefulWidget {
  const PatchedCounter({super.key});

  @override
  State<PatchedCounter> createState() => _PatchedCounterState();
}

class _PatchedCounterState extends State<PatchedCounter> {
  int _count = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() => _count++);
      wholeAppLog('[WholeApp] bytecode widget rebuilt count=$_count');
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Running from bytecode')),
      body: Center(child: Text('Count: $_count')),
      floatingActionButton: FloatingActionButton(
        onPressed: () => setState(() => _count += 100),
        child: const Icon(Icons.add),
      ),
    );
  }
}

void appMain() {
  runApp(const MaterialApp(home: PatchedCounter()));
}

/// Called by the engine's bytecode loader before the compiled main() runs.
@pragma('vm:entry-point')
String patchedTitle() {
  try {
    fitzingRegisterPatchedMain(appMain);
    return 'whole app registered';
  } catch (error, stack) {
    return 'register failed: $error\n$stack';
  }
}

@pragma('dyn-module:entry-point')
String main() => patchedTitle();
