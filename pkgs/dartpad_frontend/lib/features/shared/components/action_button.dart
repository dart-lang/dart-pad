// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:jaspr/jaspr.dart';

import 'button.dart';
import 'command_palette_actions.dart';

/// A button that renders and executes a [CommandPaletteAction].
final class ActionButton extends StatefulComponent {
  const ActionButton({
    required this.action,
    required this.context,
    this.contextualTooltip,
    this.onBusyChanged,
    super.key,
  });

  /// The command represented by this button.
  final CommandPaletteAction action;

  /// The current context supplied to [action].
  final CommandContext context;

  /// Optional context-specific detail appended to the action tooltip.
  final String? contextualTooltip;

  /// Notifies a parent when this action starts or finishes executing.
  final void Function({required bool isBusy})? onBusyChanged;

  @override
  State<ActionButton> createState() => _ActionButtonState();
}

final class _ActionButtonState extends State<ActionButton> {
  bool _isExecuting = false;

  String get _tooltip {
    final description = component.action.description.isEmpty ? component.action.label : component.action.description;
    final shortcut = component.action.resolvedDisplayKey;
    return [
      description,
      if (component.contextualTooltip case final detail? when detail.isNotEmpty) detail,
      if (shortcut.isNotEmpty) '($shortcut)',
    ].join(' - ');
  }

  void _execute() {
    if (_isExecuting || !component.action.isEnabled(component.context)) {
      return;
    }

    final action = component.action;
    final executionContext = component.context;
    final onBusyChanged = component.onBusyChanged;
    setState(() {
      _isExecuting = true;
    });
    onBusyChanged?.call(isBusy: true);
    unawaited(_runAction(action, executionContext, onBusyChanged));
  }

  Future<void> _runAction(
    CommandPaletteAction action,
    CommandContext context,
    void Function({required bool isBusy})? onBusyChanged,
  ) async {
    try {
      await action.onExecute(context);
    } finally {
      onBusyChanged?.call(isBusy: false);
      if (mounted) {
        setState(() {
          _isExecuting = false;
        });
      }
    }
  }

  @override
  Component build(BuildContext context) {
    final action = component.action;
    return Button(
      label: action.label,
      icon: action.icon,
      tooltip: _tooltip,
      disabled: _isExecuting || !action.isEnabled(component.context),
      onClick: _execute,
    );
  }
}
