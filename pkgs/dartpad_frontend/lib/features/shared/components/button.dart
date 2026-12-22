// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';

import '../../../app_styles.dart';
import '../icons.dart';

/// A reusable styled button component with consistent appearance across DartPad.
class Button extends StatelessComponent {
  const Button({
    required this.label,
    this.icon,
    this.disabled = false,
    this.onClick,
    this.tooltip,
    super.key,
  });

  /// The text label displayed on the button.
  final String label;

  /// Optional Material Symbol name displayed before the label.
  final String? icon;

  /// Whether the button is disabled.
  final bool disabled;

  /// Called when the button is clicked. Not called when [disabled] is true.
  final VoidCallback? onClick;

  /// The `title` tooltip. Defaults to [label] when null.
  final String? tooltip;

  @override
  Component build(BuildContext context) {
    return button(
      classes: 'dp-button',
      attributes: {
        'title': tooltip ?? label,
        'aria-label': label,
        if (disabled) 'disabled': '',
      },
      onClick: disabled ? null : onClick,
      [
        if (icon case final icon?) Icon(icon, size: 16, attributes: const {'aria-hidden': 'true'}),
        .text(label),
      ],
    );
  }

  static const _buttonForeground = Color('#FFFFFF');

  @css
  static List<StyleRule> get styles => [
    css('.dp-button', [
      css('&').styles(
        display: .inlineFlex,
        padding: .symmetric(vertical: 8.px, horizontal: 12.px),
        border: .none,
        radius: .circular(5.px),
        outline: const Outline(style: .none),
        cursor: .pointer,
        justifyContent: .center,
        alignItems: .center,
        gap: Gap.all(6.px),
        color: _buttonForeground,
        fontSize: 12.px,
        fontWeight: FontWeight.w500,
        whiteSpace: .noWrap,
        backgroundColor: colorDartDarkBlue,
      ),
      css('&:not(:disabled):hover').styles(
        color: _buttonForeground,
        backgroundColor: colorDartDarkBlue.highlight(_buttonForeground, 0.1),
      ),
      css('&:disabled').styles(
        opacity: 0.45,
        cursor: .defaultCursor,
      ),
    ]),
  ];
}
