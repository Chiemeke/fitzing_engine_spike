// Bytecode side: a complete replacement app with its own widgets and state.
import 'dart:async';
import 'dart:convert';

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

class Box {
  int value = 7;
  String hello(String name) => 'hi $name';
}

void check(String name, Object? Function() run) {
  wholeAppLog('[WholeApp] dyn start $name');
  try {
    wholeAppLog('[WholeApp] dyn OK $name = ${run()}');
  } catch (error) {
    wholeAppLog('[WholeApp] dyn THROW $name: $error');
  }
}

void dynamicChecks() {
  final dynamic json = jsonDecode('{"id": 5, "items": [1, 2], "name": "Ada"}');
  check('map index', () => json['id']);
  check('map index cast', () => json['id'] as int?);
  check('nested list length', () => json['items'].length);
  check('nested list index', () => json['items'][0]);
  check('null-aware toString', () => (json['missing'] ?? 'fallback').toString());
  check('string interpolation', () => '${json['name']} ${json['id']}');
  final dynamic text = 'hello';
  check('string method', () => text.toUpperCase());
  final dynamic box = Box();
  check('module method', () => box.hello('x'));
  check('module field', () => box.value);
  box.value = 9;
  check('module setter', () => box.value);
  final dynamic widget = const Text('host object');
  check('host getter', () => widget.data);
  final dynamic add = (int x) => x + 1;
  check('closure call', () => add(1));
  final dynamic list = <int>[3, 1, 2];
  check('collection method', () => list.map((dynamic e) => e * 2).toList());
  check('missing method', () => box.nope());
}

void appMain() {
  dynamicChecks();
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
