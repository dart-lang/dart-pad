// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/features/workspace/project_archive.dart';
import 'package:test/test.dart';

Map<String, Uint8List> _decodeTarGz(Uint8List bytes) {
  final tarBytes = const GZipDecoder().decodeBytes(bytes);
  final archive = TarDecoder().decodeBytes(tarBytes);
  return {
    for (final file in archive.files)
      if (file.isFile) file.name: file.readBytes() ?? Uint8List(0),
  };
}

void main() {
  group('isExportableProjectPath', () {
    for (final (path, projectRoot, expected) in [
      ('lib/main.dart', '', true),
      ('pubspec.yaml', '', true),
      ('lib/build/model.dart', '', true),
      ('packages/sub/lib/build/model.dart', 'packages/sub', true),
      ('.dart_tool/package_config.json', '', false),
      ('packages/sub/.dart_tool/package_config.json', 'packages/sub', false),
      ('.git/HEAD', '', false),
      ('packages/sub/.git/config', 'packages/sub', false),
      ('build', '', false),
      ('build/app.js', '', false),
      ('packages/sub/build/out.js', 'packages/sub', false),
      ('', '', false),
    ]) {
      test('returns $expected for "$path" (projectRoot: "$projectRoot")', () {
        expect(isExportableProjectPath(path, projectRoot: projectRoot), expected);
      });
    }
  });

  group('exportWorkspaceArchive', () {
    test('packs text, nested, binary, and empty files into a .tar.gz archive', () async {
      final api = MemoryWorkspaceResourceApi();
      addTearDown(api.dispose);

      final binaryData = Uint8List.fromList(List<int>.generate(2048, (i) => i % 256));
      await api.writeFileFromText('pubspec.yaml', 'name: my_app\n');
      await api.createFolder('lib');
      await api.createFolder('lib/src');
      await api.writeFileFromText('lib/main.dart', 'void main() => print("hello");\n');
      await api.writeFileFromText('lib/src/helper.dart', 'int add(int a, int b) => a + b;\n');
      await api.createFolder('assets');
      await api.writeFileFromBytes('assets/data.bin', binaryData);
      await api.writeFileFromBytes('empty.txt', Uint8List(0));

      final archiveBytes = await exportWorkspaceArchive(api);
      // Verify gzip magic header.
      expect(archiveBytes.length, greaterThan(2));
      expect(archiveBytes[0], 0x1F);
      expect(archiveBytes[1], 0x8B);

      final files = _decodeTarGz(archiveBytes);
      expect(
        files.keys.toSet(),
        {'pubspec.yaml', 'lib/main.dart', 'lib/src/helper.dart', 'assets/data.bin', 'empty.txt'},
      );
      expect(utf8.decode(files['pubspec.yaml']!), 'name: my_app\n');
      expect(utf8.decode(files['lib/main.dart']!), 'void main() => print("hello");\n');
      expect(utf8.decode(files['lib/src/helper.dart']!), 'int add(int a, int b) => a + b;\n');
      expect(files['assets/data.bin'], binaryData);
      expect(files['empty.txt'], isEmpty);
    });

    test('excludes generated .dart_tool, .git, and build directories while keeping source paths', () async {
      final api = MemoryWorkspaceResourceApi();
      addTearDown(api.dispose);

      await api.createFolder('.dart_tool');
      await api.writeFileFromText('.dart_tool/package_config.json', '{}');
      await api.createFolder('.git');
      await api.writeFileFromText('.git/HEAD', 'ref: refs/heads/main\n');
      await api.createFolder('build');
      await api.writeFileFromText('build/app.js', 'compiled');
      await api.createFolder('packages/sub/build');
      await api.writeFileFromText('packages/sub/build/out.js', 'compiled');
      await api.createFolder('packages/sub/lib/build');
      await api.writeFileFromText('packages/sub/lib/build/model.dart', 'class Model {}');
      await api.writeFileFromText('packages/sub/pubspec.yaml', 'name: sub\n');

      final archiveBytes = await exportWorkspaceArchive(api, projectRoot: 'packages/sub');
      final files = _decodeTarGz(archiveBytes);

      expect(
        files.keys.toSet(),
        {'packages/sub/lib/build/model.dart', 'packages/sub/pubspec.yaml'},
      );
    });
  });

  group('resolveArchiveBaseName', () {
    late MemoryWorkspaceResourceApi api;

    setUp(() => api = MemoryWorkspaceResourceApi());
    tearDown(() => api.dispose());

    test('falls back to dartpad_project when pubspec.yaml is absent', () async {
      expect(await resolveArchiveBaseName(api), 'dartpad_project');
    });

    test('uses package name from root pubspec.yaml', () async {
      await api.writeFileFromText('pubspec.yaml', 'name: my_cool_app\n');
      expect(await resolveArchiveBaseName(api), 'my_cool_app');
    });

    test('prefers pubspec.yaml under projectRoot', () async {
      await api.writeFileFromText('pubspec.yaml', 'name: root_app\n');
      await api.createFolder('example');
      await api.writeFileFromText('example/pubspec.yaml', 'name: nested_example\n');
      expect(await resolveArchiveBaseName(api, projectRoot: 'example'), 'nested_example');
    });

    test('sanitizes unsafe characters in package name', () async {
      await api.writeFileFromText('pubspec.yaml', 'name: "bad / name : *"\n');
      expect(await resolveArchiveBaseName(api), 'bad_name');
    });

    test('falls back when pubspec.yaml is invalid YAML', () async {
      await api.writeFileFromText('pubspec.yaml', 'invalid: [yaml\n');
      expect(await resolveArchiveBaseName(api), 'dartpad_project');
    });
  });
}
