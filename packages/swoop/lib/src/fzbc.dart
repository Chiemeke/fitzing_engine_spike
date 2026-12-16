import 'dart:typed_data';

/// Minimal Swoop bytecode (FZBC1) — JIT-free stack machine.
///
/// Spike goal: execute one pure function from downloaded bytes with no
/// executable-page allocation. This is not yet a full Dart VM interpreter;
/// it is the store-signed interpreter that walks patch data.
class Fzbc {
  static const magic = [0x46, 0x5a, 0x42, 0x43, 0x31]; // FZBC1
  static const expectedAnswer = 42;

  static const opHalt = 0x00;
  static const opConstI64 = 0x01;
  static const opAdd = 0x02;
  static const opSub = 0x03;
  static const opMul = 0x04;
  static const opRet = 0x05;
  static const opDup = 0x06;
  static const opDrop = 0x07;

  /// Emit bytecode for `int spikeAnswer() => 42;`.
  static Uint8List emitSpikeAnswer() {
    final code = BytesBuilder();
    code.addByte(opConstI64);
    final constBuf = ByteData(8)..setInt64(0, expectedAnswer, Endian.little);
    code.add(constBuf.buffer.asUint8List());
    code.addByte(opRet);

    final body = code.toBytes();
    final out = BytesBuilder();
    out.add(magic);
    out.addByte(1); // version
    out.addByte(0); // argc
    out.addByte(0); // reserved
    out.addByte(0); // reserved
    final len = ByteData(4)..setUint32(0, body.length, Endian.little);
    out.add(len.buffer.asUint8List());
    out.add(body);
    return out.toBytes();
  }

  static FzbcProgram parse(Uint8List bytes) {
    if (bytes.length < 5 + 1 + 1 + 2 + 4) {
      throw FormatException('FZBC truncated header');
    }
    for (var i = 0; i < magic.length; i++) {
      if (bytes[i] != magic[i]) {
        throw FormatException('Invalid FZBC magic');
      }
    }
    var o = 5;
    final version = bytes[o++];
    if (version != 1) {
      throw FormatException('Unsupported FZBC version $version');
    }
    final argc = bytes[o++];
    o += 2; // reserved
    final bd = ByteData.sublistView(bytes);
    final codeLen = bd.getUint32(o, Endian.little);
    o += 4;
    if (o + codeLen > bytes.length) {
      throw FormatException('FZBC truncated code');
    }
    return FzbcProgram(
      version: version,
      argc: argc,
      code: Uint8List.sublistView(bytes, o, o + codeLen),
    );
  }

  /// Run [program] with optional i64 [args]. Returns the RET value.
  static int run(FzbcProgram program, {List<int> args = const []}) {
    if (args.length != program.argc) {
      throw ArgumentError(
        'argc mismatch: program wants ${program.argc}, got ${args.length}',
      );
    }
    final stack = <int>[...args];
    final code = program.code;
    var ip = 0;
    final bd = ByteData.sublistView(code);

    while (ip < code.length) {
      final op = code[ip++];
      switch (op) {
        case opHalt:
          throw StateError('FZBC halted without RET');
        case opConstI64:
          if (ip + 8 > code.length) {
            throw FormatException('CONST_I64 truncated');
          }
          stack.add(bd.getInt64(ip, Endian.little));
          ip += 8;
        case opAdd:
          final b = _pop(stack);
          final a = _pop(stack);
          stack.add(a + b);
        case opSub:
          final b = _pop(stack);
          final a = _pop(stack);
          stack.add(a - b);
        case opMul:
          final b = _pop(stack);
          final a = _pop(stack);
          stack.add(a * b);
        case opRet:
          return _pop(stack);
        case opDup:
          if (stack.isEmpty) throw StateError('DUP on empty stack');
          stack.add(stack.last);
        case opDrop:
          _pop(stack);
        default:
          throw FormatException(
            'Unknown FZBC opcode 0x${op.toRadixString(16)}',
          );
      }
    }
    throw StateError('FZBC fell off end without RET');
  }

  static int _pop(List<int> stack) {
    if (stack.isEmpty) throw StateError('FZBC stack underflow');
    return stack.removeLast();
  }
}

class FzbcProgram {
  const FzbcProgram({
    required this.version,
    required this.argc,
    required this.code,
  });

  final int version;
  final int argc;
  final Uint8List code;
}
