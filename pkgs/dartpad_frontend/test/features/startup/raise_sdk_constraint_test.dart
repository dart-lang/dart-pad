// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartpad_frontend/features/shared/sdk_info.dart';
import 'package:dartpad_frontend/features/startup/project_loader.dart';
import 'package:dartpad_frontend/features/startup/raise_sdk_constraint.dart';
import 'package:test/test.dart';
import 'package:yaml/yaml.dart';

const stable = SdkInfo(id: 'dart', name: 'Dart', path: 'dart/', dartVersion: '3.14.1');
const flutterStable = SdkInfo(
  id: 'flutter',
  name: 'Flutter',
  path: 'flutter/',
  dartVersion: '3.14.0',
  flutterVersion: '3.50.1',
);
const beta = SdkInfo(id: 'dart-beta', name: 'Dart', path: 'dart-beta/', dartVersion: '3.15.0-118.1.beta');
const dartMain = SdkInfo(
  id: 'dart-main',
  name: 'Dart',
  path: 'dart-main/',
  dartVersion: '3.15.0-edge.8e8f29e404ee5451bda87d015fb45775c71355f2',
);

String? raise(String? pubspec, List<SdkInfo> sdks) {
  final project = Project([
    if (pubspec != null) ProjectFile(path: 'pubspec.yaml', bytes: Uint8List.fromList(utf8.encode(pubspec))),
  ]);
  raiseSdkConstraint(project, 'pubspec.yaml', sdks);
  final bytes = project.readFile('pubspec.yaml');
  return bytes == null ? null : utf8.decode(bytes);
}

void main() {
  for (final (sdks, constraint) in [
    ([stable], '^3.14.1-0'),
    ([dartMain, beta, stable, flutterStable], '^3.14.0-0'),
    ([dartMain, beta], '^3.15.0-0'),
    ([dartMain], '^3.15.0-0'),
  ]) {
    test('raises to $constraint for ${sdks.map((sdk) => sdk.id)}', () {
      expect(
        raise('name: sample\nenvironment:\n  sdk: ^3.12.0\n\ndependencies:\n  path: any\n', sdks),
        'name: sample\nenvironment:\n  sdk: $constraint\n\ndependencies:\n  path: any\n',
      );
    });
  }

  for (final environment in ['', 'environment:\n', 'environment:\n  flutter: ^3.50.0\n', 'environment:\n  sdk:\n']) {
    test('adds the SDK constraint when it is missing from "$environment"', () {
      final raised = loadYaml(raise('name: sample\n$environment', [stable, flutterStable])!) as YamlMap;
      expect(raised['name'], 'sample');
      expect((raised['environment'] as YamlMap)['sdk'], '^3.14.0-0');
    });
  }

  for (final pubspec in [
    'name: sample\nenvironment:\n  sdk: ^3.14.0\n',
    'name: sample\nenvironment:\n  sdk: ^3.15.0\n',
    'name: sample\nenvironment:\n  sdk: ">=3.16.0-0 <4.0.0"\n',
    'name: sample\nenvironment:\n  sdk: not a constraint\n',
    'name: sample\nenvironment: [sdk]\n',
    '- not a mapping\n',
    'invalid: [yaml',
  ]) {
    test('keeps ${jsonEncode(pubspec)} unchanged', () {
      expect(raise(pubspec, [stable, flutterStable]), pubspec);
    });
  }

  test('does nothing without a pubspec or SDKs', () {
    expect(raise(null, [stable]), isNull);
    expect(raise('name: sample\n', []), 'name: sample\n');
  });
}
