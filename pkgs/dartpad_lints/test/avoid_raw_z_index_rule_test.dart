// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// Reflective tests require test_ method names.
// ignore_for_file: non_constant_identifier_names

import 'package:analyzer_testing/analysis_rule/analysis_rule.dart';
import 'package:dartpad_lints/src/avoid_raw_z_index_rule.dart';
import 'package:test_reflective_loader/test_reflective_loader.dart';

void main() {
  defineReflectiveSuite(() {
    defineReflectiveTests(AvoidRawZIndexRuleTest);
  });
}

@reflectiveTest
class AvoidRawZIndexRuleTest extends AnalysisRuleTest {
  @override
  void setUp() {
    rule = AvoidRawZIndexRule();
    // A minimal stand-in for Jaspr's ZIndex style value. Packages must be
    // registered before super.setUp() writes the package config.
    newPackage('jaspr').addFile('lib/dom.dart', r'''
class ZIndex {
  static const ZIndex auto = ZIndex._('auto');
  const factory ZIndex(int value) = _ZIndex;
  final String value;
  const ZIndex._(this.value);
}

class _ZIndex implements ZIndex {
  const _ZIndex(this.layer);
  final int layer;
  @override
  String get value => '$layer';
}
''');
    super.setUp();
  }

  Future<void> test_constructorCall() async {
    await assertDiagnostics(
      r'''
import 'package:jaspr/dom.dart';

const layer = ZIndex(100);
''',
      [lint(48, 11)],
    );
  }

  Future<void> test_dotShorthand() async {
    await assertDiagnostics(
      r'''
import 'package:jaspr/dom.dart';

const ZIndex layer = .new(100);
''',
      [lint(55, 9)],
    );
  }

  Future<void> test_constructorCallWithVariable() async {
    const source = '''
import 'package:jaspr/dom.dart';

final number = 100;
final layer = ZIndex(number);
''';
    await assertDiagnostics(source, [lint(source.indexOf('ZIndex(number)'), 'ZIndex(number)'.length)]);
  }

  Future<void> test_keyword() async {
    await assertNoDiagnostics(r'''
import 'package:jaspr/dom.dart';

const layer = ZIndex.auto;
''');
  }

  Future<void> test_otherZIndexClass() async {
    await assertNoDiagnostics(r'''
class ZIndex {
  const ZIndex(int value);
}

const layer = ZIndex(100);
''');
  }

  Future<void> test_layersFile() async {
    final file = newFile('$testPackageLibPath/z_layers.dart', r'''
import 'package:jaspr/dom.dart';

const layer = ZIndex(100);
void style({Map<String, String>? raw}) {}
void example() => style(raw: {'z-index': '150'});
''');
    await assertNoDiagnosticsInFile(file.path);
  }

  Future<void> test_rawNumber() async {
    const source = '''
void style({Map<String, String>? raw}) {}
void example() => style(raw: {'z-index': '150'});
''';
    await assertDiagnostics(source, [lint(source.indexOf("'z-index'"), "'z-index': '150'".length)]);
  }

  Future<void> test_rawSignedNumberWithWhitespace() async {
    const source = '''
void style({Map<String, String>? raw}) {}
void example() => style(raw: {'z-index': ' -10 '});
''';
    await assertDiagnostics(source, [lint(source.indexOf("'z-index'"), "'z-index': ' -10 '".length)]);
  }

  Future<void> test_unrelatedMap() async {
    await assertNoDiagnostics(r'''
const data = {'z-index': '150'};
''');
  }

  Future<void> test_rawExpressions() async {
    await assertNoDiagnostics(r'''
void style({Map<String, String>? raw}) {}
void example(String value) {
  style(raw: {'z-index': value});
  style(raw: {'z-index': '${150}'});
  style(raw: {'z-index': 'calc(100 - var(--depth))'});
  style(raw: {'z-index': 'var(--layer2)'});
}
''');
  }

  Future<void> test_rawFromLayers() async {
    newFile('$testPackageLibPath/z_layers.dart', r'''
abstract final class ZLayers {
  static const base = 100;
}
''');
    await assertNoDiagnostics(
      r'''
import 'z_layers.dart';

void style({Map<String, String>? raw}) {}
void example() => style(raw: {'z-index': 'calc(${ZLayers.base} - var(--depth))'});
''',
    );
  }

  Future<void> test_otherRawProperty() async {
    await assertNoDiagnostics(r'''
void style({Map<String, String>? raw}) {}
void example() => style(raw: {'height': '100dvh'});
''');
  }
}
