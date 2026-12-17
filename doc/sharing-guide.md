# Sharing guide

You can share a DartPad project with a link. DartPad can load code from a GitHub Gist, a pub.dev package, a hosted tar archive, or a bundled sample.

## Share with a gist

DartPad uses GitHub [gists](https://gist.github.com/) to publicly share your code.

1. Create a public gist with your Dart files, for example `main.dart`.
2. Open DartPad with the gist ID, without the username. For example, to open [gist.github.com/5c0e154dd50af4a9ac856908061291bc](https://gist.github.com/5c0e154dd50af4a9ac856908061291bc), use [dartpad.dev/?gist=5c0e154dd50af4a9ac856908061291bc](https://dartpad.dev/?gist=5c0e154dd50af4a9ac856908061291bc).

`id=<gist-id>` is an alias for `gist=<gist-id>`, so existing `dartpad.dev/?id=...` links still work.

How DartPad reads a gist:

- Dart files at the root of the gist move into `lib/`. For example, `main.dart` becomes `lib/main.dart`. You can still use the original paths in the URL, for example `file=main.dart`.
- If the gist has no `pubspec.yaml`, DartPad generates one. It adds a dependency for each `package:` import in your code. See [Package support](package-support.md).
- DartPad uses Flutter if your code imports Flutter, otherwise Dart. Use `sdk=dart` or `sdk=flutter` to choose.

Some example gists:

- [gist.github.com/4a68e553746602d851ab3da6aeafc3dd](https://gist.github.com/4a68e553746602d851ab3da6aeafc3dd)
- [gist.github.com/a1d5666d6b54a45eb170b897895cf757](https://gist.github.com/a1d5666d6b54a45eb170b897895cf757)

## Share a pub.dev package

Use `package=<name>` to open the latest version of a package from pub.dev. Add `version=<version>` for an exact version. For example, to open a package's example:

```text
https://dartpad.dev/?package=<name>&root=example&file=example/lib/main.dart
```

## Share an archive

Use `url=<url>` to open a tar archive, optionally gzip compressed. The server that hosts the archive must allow cross-origin requests from `dartpad.dev`.

## Query parameters

See [Link or embed](../README.md#link-or-embed) in the DartPad README for the full list of query parameters and their defaults.

## Changes from the previous DartPad

- `sample` now selects a bundled sample. It is no longer an alias for `id`. Use `gist` or `id` for gists.
- `channel` only selects the API docs channel for `sample_id`. To choose an SDK, use `sdk`.
- `run` is ignored.

Happy sharing!

## Share within DartPad

DartPad previously supported sharing and updating Gists directly within the DartPad UI. This is no longer supported. To provide feedback on or support for a potential replacement, check out https://github.com/dart-lang/dart-pad/issues/2733.
