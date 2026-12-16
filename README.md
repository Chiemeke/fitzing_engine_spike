# Swoop

Swoop — self-hosted over-the-air updates for Flutter. This example app proves
signed OTA patch apply on a physical iPhone: download/stage a signed `.swoop`, interpret FZBC1 bytecode
without JIT, return `42`.

## Quick start

Generate your own signing key: `./scripts/keygen.sh` — put the printed hex in
your app and pass it to `PatchApplier` / `verifySignature`.

```bash
# Unit-test the interpreter
cd packages/swoop && dart pub get && dart test

# Pack a signed spike patch (needs ~/.swoop/signing_key.pem)
./scripts/pack_spike_patch.sh ios arm64

# Run on a physical device
flutter run --release -d <iphone-id>
# In-app: Stage sample patch → Apply staged (FZBC)
```

See [BUILD.md](BUILD.md) for local-engine and `SWOOP_INTERPRETER_PROVED`.

## Hosting patches

Host a static `manifest.json` on any static host (GitHub Releases, S3). No Swoop server needed.

```json
{"patches":[{"number":3,"platform":"ios","abi":"arm64","appVersion":"1.0.0+1","engineRevision":"<sha>","channel":"stable","url":"https://.../p3.swoop","sha256":"<hex>","dbc":{"url":"https://.../p3.swoopbc","sha256":"<hex>"},"link":{"url":"https://.../p3.swooplink","sha256":"<hex>"}}]}
```

`dbc` and `link` are optional. `link` requires `dbc`.

Sign the manifest with the same developer key that signs the patches. This writes `manifest.json.sig` (64 raw Ed25519 bytes) next to it:

```bash
cd packages/swoop
dart run swoop:sign_manifest --key ~/.swoop/signing_key.pem manifest.json
```

Upload `manifest.json` and `manifest.json.sig` together. The client fetches `<manifestUrl>.sig` and verifies it before parsing the manifest.

```dart
await SwoopClient(
  manifestUrl: Uri.parse('https://github.com/you/repo/releases/latest/download/manifest.json'),
  publicKey: SwoopKeys.fromHex('<hex>'), engineRevision: '<sha>', appVersion: '1.0.0+1',
  platform: SwoopPlatform.ios, abi: 'arm64', stagingDir: Directory('<app support dir>'),
).sync(); // null when the manifest lists no patch
```

The client writes `staged.swoop`, `staged.swoopbc` and `staged.swooplink` into `stagingDir`, the names the engine reads at cold start. Each `sha256` is of the whole file. Removing an entry deletes all three on next sync (rollback). A failed fetch, bad signature or bad sha leaves the staged files unchanged.

## Layout

| Path | Purpose |
| --- | --- |
| `packages/swoop` | FZPATCH1 parse/verify + FZBC1 interpreter |
| `lib/main.dart` | Device checklist UI |
| `scripts/pack_spike_patch.sh` | Emit BC + pack `.swoop` |
| `scripts/sync_engine.sh` | Bootstrap full Flutter engine sources |
