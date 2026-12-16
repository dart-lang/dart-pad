# Package support

DartPad resolves packages in the browser. A WebWorker runs an embedded `pub`
client that downloads packages from [pub.dev](https://pub.dev). There is no
list of approved packages.

## Add a dependency

- Projects with a `pubspec.yaml`: add the package to `dependencies`. DartPad
  runs `pub get` when the project loads, and again before Run when needed.
- Gists without a `pubspec.yaml`: DartPad generates one. It adds a dependency
  for each `package:` import and export in the Dart files. Flutter projects
  also get `material_ui` and `cupertino_ui`.

If a project uses `dev_dependencies` or `dependency_overrides` that DartPad
cannot resolve, DartPad removes them and leaves them as comments. The original
file is saved as `pubspec.original.dartpad.yaml`. DartPad never changes
`dependencies`. Therefore, if your project includes a dependency which
DartPad cannot resolve (e.g., a path dependency pointing outside of project root)
your project will fail on `pub get`.

## Limits

DartPad compiles for the web. A package works only if it supports the web
platform:

- Dart packages must not import `dart:io`, `dart:ffi`, or other libraries that
  are not available on the web.
- Flutter plugins must have a web implementation. Plugins that use only native
  Android or iOS code do not work.
- Hosted packages come from pub.dev, or from the pub repository that the
  DartPad deployment uses.

SDK versions are fixed to the bundled SDKs. Packages must allow one of those
SDK versions. Use `sdk=dart:<version>` or `sdk=flutter:<version>` to select one.

Self-hosted deployments can use a different pub repository. See
[Customizing the pub repository URL](../pkgs/dartpad_frontend/doc/development.md#customizing-the-pub-repository-url).

## Report a problem

If a package that supports the web fails in DartPad, file an
[issue](https://github.com/dart-lang/dart-pad/issues) with the package name and
a link that reproduces the problem.
