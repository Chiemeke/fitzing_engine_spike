#!/usr/bin/env dart
// Emit FZBC1 spike bytecode (int spikeAnswer() => 42).
//
// Usage:
//   dart run tools/emit_spike_bc.dart --out /tmp/spike.bc

import 'dart:io';

import 'package:swoop/swoop.dart';

void main(List<String> args) {
  var out = '/tmp/spike.bc';
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--out' && i + 1 < args.length) out = args[++i];
  }
  final bytes = Fzbc.emitSpikeAnswer();
  File(out).writeAsBytesSync(bytes);
  stdout.writeln('wrote ${bytes.length} bytes -> $out (expect ${Fzbc.expectedAnswer})');
}
