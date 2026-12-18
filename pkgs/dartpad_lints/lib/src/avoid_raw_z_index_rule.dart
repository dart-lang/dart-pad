// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:analyzer/analysis_rule/analysis_rule.dart';
import 'package:analyzer/analysis_rule/rule_context.dart';
import 'package:analyzer/analysis_rule/rule_visitor_registry.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:analyzer/error/error.dart';

/// Discourages defining z-index values outside `z_layers.dart`.
///
/// It reports Jaspr `ZIndex(...)` constructor calls and raw `'z-index'` style
/// entries containing a plain integer string, except in `z_layers.dart`.
/// Keywords, interpolations, and more complex raw expressions are allowed.
final class AvoidRawZIndexRule extends AnalysisRule {
  /// The diagnostic reported for a z-index that is not a named layer.
  static const code = LintCode(
    'avoid_raw_z_index',
    'Avoid raw z-index values outside z_layers.dart.',
    correctionMessage: 'Use a named layer from ZLayers, or add one there.',
  );

  /// The file name that defines the named layers.
  static const layersFileName = 'z_layers.dart';

  /// Whether [path] is a file that may define z-index layers.
  static bool isLayersFile(String path) => path.endsWith('/$layersFileName') || path.endsWith('\\$layersFileName');

  /// Creates the rule.
  AvoidRawZIndexRule()
    : super(
        name: 'avoid_raw_z_index',
        description: 'Avoid raw z-index values outside z_layers.dart.',
      );

  @override
  LintCode get diagnosticCode => code;

  @override
  void registerNodeProcessors(RuleVisitorRegistry registry, RuleContext context) {
    if (isLayersFile(context.definingUnit.file.path)) {
      return;
    }
    final visitor = _Visitor(this);
    registry
      ..addInstanceCreationExpression(this, visitor)
      ..addDotShorthandConstructorInvocation(this, visitor)
      ..addMapLiteralEntry(this, visitor);
  }
}

final class _Visitor extends SimpleAstVisitor<void> {
  _Visitor(this.rule);

  final AvoidRawZIndexRule rule;

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    if (_isJasprZIndex(node.constructorName.element)) {
      rule.reportAtNode(node);
    }
  }

  @override
  void visitDotShorthandConstructorInvocation(DotShorthandConstructorInvocation node) {
    if (_isJasprZIndex(node.element)) {
      rule.reportAtNode(node);
    }
  }

  @override
  void visitMapLiteralEntry(MapLiteralEntry node) {
    final key = node.key;
    final value = node.value;
    final map = node.parent;
    final argument = map?.parent;
    if (map is SetOrMapLiteral &&
        argument is NamedExpression &&
        argument.name.label.name == 'raw' &&
        key is StringLiteral &&
        key.stringValue == 'z-index' &&
        value is SimpleStringLiteral &&
        RegExp(r'^[+-]?[0-9]+$').hasMatch(value.value.trim())) {
      rule.reportAtNode(node);
    }
  }

  /// Whether [constructor] creates Jaspr's `ZIndex` style value.
  static bool _isJasprZIndex(ConstructorElement? constructor) {
    final type = constructor?.enclosingElement;
    return type?.name == 'ZIndex' && type!.library.uri.toString().startsWith('package:jaspr/');
  }
}
