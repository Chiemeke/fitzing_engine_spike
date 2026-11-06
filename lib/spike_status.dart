/// Tracks what the engine spike has proven on a physical device.
///
/// Flip [interpreterProvedOnDevice] only after a release `--local-engine`
/// build (or store binary with the signed FZBC interpreter) executes one
/// downloaded bytecode function with no JIT / no executable pages.
class SpikeStatus {
  static const engineRevision = String.fromEnvironment(
    'FITZING_ENGINE_REVISION',
    defaultValue: '425cfb54d01a9472b3e81d9e76fd63a4a44cfbcb',
  );

  /// Proved 2026-11-04 on Daniel's iPhone (profile AOT): Stage+Apply returned
  /// 42 with marker `FITZING_SPIKE_GATE_PASS`, no JIT crash. Override with
  /// `--dart-define=FITZING_INTERPRETER_PROVED=false` if re-validating.
  ///
  /// Full Flutter UI patching still needs the custom engine Dart interpreter.
  static const interpreterProvedOnDevice = bool.fromEnvironment(
    'FITZING_INTERPRETER_PROVED',
    defaultValue: true,
  );

  static const notes = interpreterProvedOnDevice
      ? 'Interpreter proved on device. Safe to wire Fitzing apply hooks.'
      : 'Run Stage + Apply on a physical iPhone. Flip FITZING_INTERPRETER_PROVED '
          'only after apply returns 42 with no JIT crash.';
}
