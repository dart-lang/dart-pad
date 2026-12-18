// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';

import '../../../app_styles.dart';

/// A component that groups multiple buttons or items horizontally with cohesive
/// styling and borders.
class ButtonGroup extends StatelessComponent {
  const ButtonGroup({
    required this.children,
    super.key,
  });

  /// The list of buttons or components aligned in the group.
  final List<Component> children;

  @override
  Component build(BuildContext context) {
    return div(
      classes: 'button-group',
      children,
    );
  }

  @css
  static List<StyleRule> get styles => [
    css('.button-group', [
      css('&').styles(
        display: .inlineFlex,
        margin: .symmetric(horizontal: 4.px),
        border: .all(color: colorBorder, width: 2.px),
        radius: .circular(6.px),
        alignItems: .center,
        backgroundColor: colorSurface,
      ),
      css('& > :not(.custom-tooltip), & .icon-button, & .device-dropdown-trigger, & .runtime-button').styles(
        border: .none,
        radius: .circular(0.px),
      ),
      css(
        '& > *:first-child, & > *:first-child .icon-button, & > *:first-child .device-dropdown-trigger, & > *:first-child .runtime-button',
      ).styles(
        radius: .only(topLeft: .circular(4.px), bottomLeft: .circular(4.px)),
      ),
      css('& > :nth-last-child(1 of :not(.custom-tooltip))', [
        css('&, & .icon-button, & .device-dropdown-trigger, & .runtime-button').styles(
          radius: .only(topRight: .circular(4.px), bottomRight: .circular(4.px)),
        ),
      ]),
      css('& > :nth-last-child(n+2 of :not(.custom-tooltip))').styles(
        border: .only(
          right: .solid(color: colorBorder, width: 1.px),
        ),
      ),
    ]),
  ];
}
