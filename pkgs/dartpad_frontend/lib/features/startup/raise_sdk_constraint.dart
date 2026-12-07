// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:typed_data';

import 'package:pub_semver/pub_semver.dart';
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

import '../shared/sdk_info.dart';
import 'generated_pubspec.dart';
import 'project_loader.dart';

void raiseSdkConstraint(Project project, String pubspecPath, Iterable<SdkInfo> sdks) {
  final bytes = project.readFile(pubspecPath);
  if (bytes == null || sdks.isEmpty) {
    return;
  }
  final YamlEditor editor;
  try {
    editor = YamlEditor(utf8.decode(bytes));
  } on FormatException {
    return;
  }
  final pubspec = editor.parseAt([]);
  if (pubspec is! YamlMap) {
    return;
  }

  final lowest = sdks
      .map((sdk) => generatedSdkConstraint(sdk.dartVersion))
      .reduce((a, b) => _minimum(a)! <= _minimum(b)! ? a : b);
  final environment = pubspec['environment'];
  if (environment != null && environment is! Map) {
    return;
  }
  final current = environment is Map ? environment['sdk'] : null;
  final currentMinimum = current is String ? _minimum(current) : Version.none;
  if (currentMinimum == null || currentMinimum >= _minimum(lowest)!) {
    return;
  }

  if (environment is Map) {
    editor.update(['environment', 'sdk'], lowest);
  } else {
    editor.update(['environment'], {'sdk': lowest});
  }
  project.writeFile(pubspecPath, Uint8List.fromList(utf8.encode(editor.toString())));
}

Version? _minimum(String constraint) {
  try {
    final range = VersionConstraint.parse(constraint);
    return range is VersionRange ? range.min ?? Version.none : null;
  } on FormatException {
    return null;
  }
}
