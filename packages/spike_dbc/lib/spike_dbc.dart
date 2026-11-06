/// Tiny dynamic module for the UI interpreter / multi-fn linker proof.
String patchedTitle() => 'Hello from DBC patch';

String patchedSubtitle() => 'DBC subtitle OK';

/// Arity-matched top-level source for SpikeInstanceAnchor.describe.
/// (Class-containing DBC currently SIGABRTs in ReadObjectContents —
/// tracked as bug dbc_classes; use top-level until that loads cleanly.)
String patchedDescribe(Object _) => 'instance method OTA LIVE';

@pragma('dyn-module:entry-point')
String main() => patchedTitle();
