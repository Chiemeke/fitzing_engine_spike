import 'dart:typed_data';

import 'package:fitzing_patch_runtime/fitzing_patch_runtime.dart';
import 'package:test/test.dart';

void main() {
  test('spike answer bytecode returns 42', () {
    final bytes = Fzbc.emitSpikeAnswer();
    final program = Fzbc.parse(bytes);
    expect(Fzbc.run(program), Fzbc.expectedAnswer);
  });

  test('add mul program', () {
    // CONST 6; CONST 7; MUL; RET => 42
    final body = <int>[
      Fzbc.opConstI64,
      ..._i64le(6),
      Fzbc.opConstI64,
      ..._i64le(7),
      Fzbc.opMul,
      Fzbc.opRet,
    ];
    final bytes = <int>[
      ...Fzbc.magic,
      1,
      0,
      0,
      0,
      ..._u32le(body.length),
      ...body,
    ];
    final program = Fzbc.parse(Uint8List.fromList(bytes));
    expect(Fzbc.run(program), 42);
  });
}

List<int> _i64le(int v) {
  final b = ByteData(8)..setInt64(0, v, Endian.little);
  return b.buffer.asUint8List();
}

List<int> _u32le(int v) {
  final b = ByteData(4)..setUint32(0, v, Endian.little);
  return b.buffer.asUint8List();
}
