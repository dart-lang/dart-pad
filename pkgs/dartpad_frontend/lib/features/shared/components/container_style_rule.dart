// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:jaspr/dom.dart';

/// Style rule that renders a CSS `@container` query.
///
/// The queried ancestor must set `container-type`.
class ContainerStyleRule implements StyleRule {
  const ContainerStyleRule(this.query, this.styles);

  final String query;
  final List<StyleRule> styles;

  @override
  String toCss([String indent = '']) {
    const blockInset = '  ';
    return '$indent@container $query {\n'
        '${styles.map((r) => '${r.toCss('$indent$blockInset')}\n').join()}'
        '$indent}';
  }
}
