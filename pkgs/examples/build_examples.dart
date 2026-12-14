// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:path/path.dart' as p;
import 'package:tar/tar.dart';

void main(List<String> args) {
  final argParser = ArgParser()
    ..addFlag(
      'help',
      abbr: 'h',
      negatable: false,
      help: 'Display this help output.',
    );

  final argResults = argParser.parse(args);

  if (argResults['help'] as bool) {
    print(argParser.usage);
    exit(0);
  }

  final builder = ExamplesBuilder();
  builder.parse();
  builder.generate();
}

class ExampleConfig implements Comparable<ExampleConfig> {
  /// Optional sub-grouping used as a divider label in the dropdown menu
  /// (e.g. `"Dart"`, `"Flutter"`).
  final String? subcategory;

  /// Unique kebab-case identifier for the sample (e.g. `"counter"`).
  final String id;

  /// Human-readable display name shown in the UI.
  final String name;

  /// Directory name under `lib/projects/` that contains the sample source.
  final String projectDir;

  /// Optional path to a logo image served from the web root
  /// (e.g. `"images/flutter_logo_192.png"`).
  final String? icon;

  /// Optional project-relative file to open when this example is selected.
  final String? initialFile;

  /// Original position in `examples.json`, used to preserve declaration order.
  final int index;

  ExampleConfig({
    this.subcategory,
    required this.id,
    required this.name,
    required this.projectDir,
    this.icon,
    this.initialFile,
    this.index = 0,
  });

  factory ExampleConfig.fromJson(Map<String, Object?> json, {int index = 0}) {
    return ExampleConfig(
      subcategory: json['subcategory'] as String?,
      id: json['id'] as String,
      name: json['name'] as String,
      projectDir: json['projectDir'] as String,
      icon: json['icon'] as String?,
      initialFile: json['initialFile'] as String?,
      index: index,
    );
  }

  String get archiveFileName => '$id.tar';
  String get archiveRelativeUrl => 'examples/$archiveFileName';

  String get varName {
    var gen = id;
    while (gen.contains('-')) {
      final index = gen.indexOf('-');
      gen = gen.substring(0, index) + gen.substring(index + 1, index + 2).toUpperCase() + gen.substring(index + 2);
    }
    return '_$gen';
  }

  String get sourceDef {
    final buf = StringBuffer('const $varName = Example(\n');
    buf.writeln("  name: '$name',");
    buf.writeln("  id: '$id',");
    if (subcategory != null) {
      buf.writeln("  subcategory: '$subcategory',");
    }
    if (icon != null) {
      buf.writeln("  icon: '$icon',");
    }
    if (initialFile != null) {
      buf.writeln("  initialFile: '$initialFile',");
    }
    buf.writeln("  archivePath: '$archiveRelativeUrl',");
    buf.write(');');
    return buf.toString();
  }

  @override
  int compareTo(ExampleConfig other) {
    return index.compareTo(other.index);
  }
}

class ExamplesBuilder {
  late final List<ExampleConfig> examples;
  static const _webExamplesDir = '../dartpad_frontend/web/examples';
  static const _generatedCodePath = '../dartpad_frontend/lib/features/startup/examples.g.dart';

  // Unix mode 0644 gives the owner read/write access and everyone else read
  // access. Permission modes are conventionally written in octal (radix 8).
  static final _archiveFileMode = int.parse('644', radix: 8);

  void parse() {
    final jsonFile = File('examples.json');
    if (!jsonFile.existsSync()) {
      stderr.writeln('examples.json not found.');
      exit(1);
    }

    final json = jsonDecode(jsonFile.readAsStringSync()) as List;
    examples = [
      for (final (i, j) in json.indexed) ExampleConfig.fromJson(j as Map<String, Object?>, index: i),
    ];

    var hadFailure = false;
    void fail(String message) {
      stderr.writeln(message);
      hadFailure = true;
    }

    final ids = <String>{};
    for (final example in examples) {
      if (!RegExp(r'^[a-z0-9]+(?:-[a-z0-9]+)*$').hasMatch(example.id)) {
        fail('Illegal example ID: ${example.id}');
      } else if (!ids.add(example.id)) {
        fail('Duplicate example ID: ${example.id}');
      }

      final projectPath = example.projectDir;
      if (!Directory(projectPath).existsSync()) {
        fail('Project directory $projectPath not found.');
      }

      final pubspecPath = p.join(projectPath, 'pubspec.yaml');
      if (!File(pubspecPath).existsSync()) {
        fail('pubspec.yaml missing in $projectPath.');
      }

      final readmePath = p.join(projectPath, 'README.md');
      if (!File(readmePath).existsSync()) {
        fail('README.md missing in $projectPath.');
      }

      if (example.initialFile != null) {
        final initialFullPath = p.join(projectPath, example.initialFile);
        if (!File(initialFullPath).existsSync()) {
          fail('Initial file ${example.initialFile} missing in $projectPath.');
        }
      }

      final hasEntry =
          File(p.join(projectPath, 'bin/main.dart')).existsSync() ||
          File(p.join(projectPath, 'lib/main.dart')).existsSync();
      if (!hasEntry) {
        fail('Entry file (bin/main.dart or lib/main.dart) missing in $projectPath.');
      }
    }

    for (final requiredId in ['dart', 'flutter', 'counter']) {
      if (!ids.contains(requiredId)) {
        fail('The $requiredId example is required.');
      }
    }

    if (hadFailure) {
      exit(1);
    }

    examples.sort();
  }

  void generate() {
    // 1. Pack tar files
    final outputDir = Directory(_webExamplesDir);
    if (outputDir.existsSync()) {
      outputDir.deleteSync(recursive: true);
    }
    outputDir.createSync(recursive: true);

    for (final example in examples) {
      final tarFile = File(p.join(outputDir.path, example.archiveFileName));
      tarFile.writeAsBytesSync(_archiveBytes(example));
      print('Packaged ${example.id} -> ${tarFile.path}');
    }

    // 2. Generate examples.g.dart
    final codeFile = File(_generatedCodePath);
    codeFile.parent.createSync(recursive: true);
    codeFile.writeAsStringSync(_generateSourceContent());
    print('Wrote ${codeFile.path}');
  }

  String _generateSourceContent() {
    final buf = StringBuffer('''
// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// This file has been automatically generated by
// `pkgs/examples/build_examples.dart` - please do not edit it manually.

import 'example.dart';
export 'example.dart';

abstract final class Examples {
  static const List<Example> all = [
${_generateAllList()}
  ];

  static Example? getById(String id) {
    for (final example in all) {
      if (example.id == id) {
        return example;
      }
    }
    return null;
  }

  static const Example defaultExample = _counter;
}

''');

    buf.write(examples.map((e) => e.sourceDef).join('\n'));
    buf.writeln();
    return _normalizeLineEndings(buf.toString());
  }

  String _generateAllList() {
    final buf = StringBuffer();
    String? currentSubcategory;
    for (var i = 0; i < examples.length; i++) {
      final example = examples[i];
      if (example.subcategory != currentSubcategory) {
        if (i > 0) {
          buf.writeln();
        }
        if (example.subcategory != null) {
          buf.writeln('    // ${example.subcategory} Examples');
        }
        currentSubcategory = example.subcategory;
      }
      buf.write('    ${example.varName},');
      if (i < examples.length - 1) {
        buf.writeln();
      }
    }
    return buf.toString();
  }

  List<int> _archiveBytes(ExampleConfig example) {
    final projectDir = Directory(example.projectDir);
    late List<int> bytes;
    final sink = tarConverter.startChunkedConversion(
      ByteConversionSink.withCallback((data) => bytes = data),
    );

    for (final file in _projectFiles(projectDir)) {
      final relativePath = _relativeProjectPath(file, projectDir);
      sink.add(TarEntry.data(TarHeader(name: relativePath, mode: _archiveFileMode), file.readAsBytesSync()));
    }

    sink.close();
    return bytes;
  }

  List<File> _projectFiles(Directory projectDir) {
    final files = projectDir.listSync(recursive: true).whereType<File>().where((file) {
      final rel = _relativeProjectPath(file, projectDir);
      return !rel.startsWith('.dart_tool/') && !rel.startsWith('.git/') && rel != 'pubspec.lock';
    }).toList();
    files.sort((a, b) => _relativeProjectPath(a, projectDir).compareTo(_relativeProjectPath(b, projectDir)));
    return files;
  }

  String _relativeProjectPath(File file, Directory projectDir) =>
      p.relative(file.path, from: projectDir.path).replaceAll(r'\', '/');

  String _normalizeLineEndings(String value) => value.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
}
