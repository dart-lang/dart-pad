# Development details

For initial setup, serving, testing, and building, see the
[README](../../../README.md#develop-locally). The packages share the
[Dart workspace](../../../pubspec.yaml) at the repository root; resolve Dart
dependencies there.

## SDK runtime assets

Run from `dartpad_frontend` when runtime assets are missing or to refresh SDKs:

```bash
dart run tool/setup_sdk_assets.dart
```

| Output                   | Purpose                                              |
| ------------------------ | ---------------------------------------------------- |
| `web/dartpad/` (ignored) | Worker, sandbox, compiler, and SDK assets            |
| `lib/sdks.g.dart`        | Available SDK versions and the default SDK selection |

- [setup_sdk_assets.dart](../tool/setup_sdk_assets.dart) prepares Stable, Beta,
  and Dev runtimes for Dart, and Stable and Beta for Flutter. Flutter bundles use
  `--web-sdk=copy` with their matching Dart SDK. Flutter Main is temporarily
  excluded because `dartpad 0.2.1` cannot compile its `ffi` dependency for web.
- All channels are resolved on each run. Stable remains the default. When
  refreshing assets, include the regenerated SDK manifest in the change.
- SDK versions come from each bundle's `version.json`. Missing or invalid version
  metadata, including an entirely missing required bundle, fails setup before
  the existing runtime assets are replaced. Setup requires all configured Dart
  and Flutter channels; manifest generation can explicitly request Dart only.

## Bundled examples

Run from `pkgs/examples`:

```bash
dart run build_examples.dart
```

This generates `web/examples/*.tar` and `lib/features/startup/examples.g.dart`
in `dartpad_frontend`.
See the [examples README](../../examples/README.md) for adding or changing a sample.

## CodeMirror bundles

Rebuild after changing the TypeScript editor or grammar sources. Node.js and npm
are required. From `pkgs`:

```bash
cd codemirror-lang-dart
npm ci
npm run build
cd ../codemirror-dart
npm ci
npm run build
```

See [codemirror-dart](../../codemirror-dart/README.md) and
[codemirror-lang-dart](../../codemirror-lang-dart/README.md) for package-specific
checks and generated outputs.

## Customizing the pub repository URL

By default, both the WebWorker's embedded `pub` client and `?package=` project
loading talk to `https://pub.dev`. Self-hosted deployments can point both at a
custom pub repository or mirror by adding a `<meta>` tag in `web/index.html`
inside `<head>`:

```html
<meta name="dartpad-pub-hosted-url" content="https://pub.example.com">
```

Both the repository metadata endpoint and any archive download host returned in
`archive_url` must serve CORS headers (`Access-Control-Allow-Origin`) for
browser requests.

For local development with `jaspr serve` (or single-compiler builds without
`build.yaml`'s multi-compiler `release_options.compilers` map), you can also
pass `--dart-define=PUB_HOSTED_URL=https://pub.example.com`. The `<meta>` tag
takes precedence when both are set, and works identically across both the
`dart2wasm` and `dart2js` bundles emitted by `jaspr build --experimental-wasm`.
