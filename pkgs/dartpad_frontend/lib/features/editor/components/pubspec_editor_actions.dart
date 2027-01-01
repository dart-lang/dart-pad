// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:jaspr/jaspr.dart';

import '../../shared/components/action_button.dart';
import '../../shared/components/command_palette_actions.dart';
import 'editor_floating_action.dart';

/// Displays a path-aware Pub get action for an active Pub metadata file.
final class PubspecEditorActions extends StatefulComponent {
  /// Creates the floating Pub get action for [activeFile].
  const PubspecEditorActions({
    required this.activeFile,
    required this.context,
    this.action = pubGetAction,
    super.key,
  });

  /// The path shown in the active editor tab.
  final String activeFile;

  /// The command context passed to [action].
  final CommandContext context;

  /// The command rendered by this component.
  final CommandPaletteAction action;

  @override
  State<PubspecEditorActions> createState() => _PubspecEditorActionsState();
}

final class _PubspecEditorActionsState extends State<PubspecEditorActions> {
  bool _busy = false;

  void _onBusyChanged({required bool isBusy}) {
    if (!mounted || _busy == isBusy) {
      return;
    }
    setState(() {
      _busy = isBusy;
    });
  }

  @override
  Component build(BuildContext context) {
    if (basenameWorkspacePath(component.activeFile) case != 'pubspec.yaml' && != 'pubspec.lock') {
      return const .empty();
    }

    final directory = parentWorkspacePath(component.activeFile);
    return EditorFloatingAction(
      className: 'pubspec-editor-actions',
      busy: _busy,
      child: ActionButton(
        action: component.action,
        context: component.context,
        contextualTooltip: 'Run pub get in ${directory.isEmpty ? 'project root' : directory}',
        onBusyChanged: _onBusyChanged,
      ),
    );
  }
}
