// Host side of the whole-app bytecode experiment: compiled app code stays here,
// Flutter is kept available to the bytecode module through the dynamic interface.
import 'package:flutter/material.dart';

void main() {
  runApp(const MaterialApp(home: Scaffold(body: Center(child: Text('Compiled host')))));
}
