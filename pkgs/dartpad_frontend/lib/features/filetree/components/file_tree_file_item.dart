// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:js_interop';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_content/components/file_icon.dart';
import 'package:web/web.dart' as web;

import '../../shared/components/context_menu.dart';
import '../file_tree_models.dart';
import '../file_tree_test_ids.dart';
import 'file_tree_delete.dart';
import 'file_tree_input_item.dart';
import 'file_tree_row.dart';

/// A stateful item representing a file node.
class FileTreeFileItem extends StatefulComponent {
  const FileTreeFileItem({
    required this.node,
    required this.depth,
    required this.state,
    required this.actions,
    this.onFileOpened,
    required this.selectedPath,
    this.isCreating = false,
    required this.onSelect,
    this.confirmDelete,
    this.contextMenu,
    super.key,
  });

  /// The file node that this item represents.
  final FileTreeFileNode node;

  /// The depth of this item in the file tree, used to determine indentation.
  final int depth;

  /// The current state of the file tree.
  final FileTreeState state;

  /// The actions available for file tree manipulation.
  final FileTreeActions actions;

  /// Called after this file successfully opens.
  final VoidCallback? onFileOpened;

  /// The path of the currently selected node, if any.
  final String? selectedPath;

  /// Whether a creation input is open elsewhere in the tree.
  final bool isCreating;

  /// Callback when this file item is selected.
  final void Function(String path) onSelect;

  /// Optional callback to confirm deletion of this file.
  final bool Function(String message)? confirmDelete;

  /// The context menu controller used to show right-click menus.
  final ContextMenuController? contextMenu;

  @override
  State<FileTreeFileItem> createState() => _FileTreeFileItemState();
}

class _FileTreeFileItemState extends State<FileTreeFileItem> {
  final _rowKey = GlobalNodeKey<web.HTMLElement>();
  bool _isRenaming = false;

  @override
  void initState() {
    super.initState();
    final path = component.node.resource.path;
    final active = component.selectedPath == null && component.state.activeFile == path;
    if (active && !component.isCreating) {
      _scrollIntoView();
    }
  }

  @override
  void didUpdateComponent(FileTreeFileItem oldComponent) {
    super.didUpdateComponent(oldComponent);
    final path = component.node.resource.path;
    final active = component.selectedPath == null && component.state.activeFile == path;
    final oldActive = oldComponent.selectedPath == null && oldComponent.state.activeFile == path;
    if (active && !oldActive && !component.isCreating) {
      _scrollIntoView();
    }
  }

  void _scrollIntoView() {
    unawaited(
      Future<void>.delayed(Duration.zero, () {
        final node = _rowKey.currentNode;
        if (node != null) {
          scrollFileTreeRowIntoView(node, depth: component.depth);
        }
      }),
    );
  }

  @override
  Component build(BuildContext context) {
    final path = component.node.resource.path;
    final openable = component.node.openable;
    final selected = component.selectedPath == path;
    final active = component.selectedPath == null && component.state.activeFile == path;
    final dim = component.node.isIgnored;

    if (_isRenaming) {
      return FileTreeInputItem(
        initialValue: component.node.resource.basename,
        depth: component.depth,
        icon: _fileIcon(component.node.resource.basename),
        checkConflict: (newName) => component.state.checkFileTreeConflict(
          currentPath: path,
          newName: newName,
        ),
        onConfirm: (newName) async {
          setState(() {
            _isRenaming = false;
          });
          final newPath = joinWorkspacePath(parentWorkspacePath(path), newName);
          await component.actions.renameFile(path, newName);
          component.onSelect(newPath);
        },
        onCancel: () {
          setState(() {
            _isRenaming = false;
          });
        },
      );
    }

    return FileTreeRow(
      key: _rowKey,
      depth: component.depth,
      classes: [
        'file-tree-item file',
        if (active) 'active',
        if (selected) 'selected',
        if (dim) 'dim',
        if (!openable) 'binary',
      ].join(' '),
      path: path,
      isDraggable: !component.state.busy,
      onContextMenu: component.contextMenu == null
          ? null
          : (coordinates) => _showContextMenu(
              path,
              coordinates: coordinates,
              openable: openable,
            ),
      attributes: {
        'data-testid': FileTreeTestIds.fileRow(path),
        'title': openable ? path : '$path — binary preview is not available',
        'tabindex': '0',
        'role': 'treeitem',
        'aria-disabled': openable ? 'false' : 'true',
      },
      events: {
        'click': (web.Event event) {
          event.stopPropagation();
          component.actions.clearOperationError();
          component.onSelect(path);
          if (openable) {
            unawaited(_openWorkspaceFile(path));
          }
        },
        'keydown': (web.Event event) {
          final keyboardEvent = event as web.KeyboardEvent;
          if (openable && (keyboardEvent.key == 'Enter' || keyboardEvent.key == ' ')) {
            component.onSelect(path);
            unawaited(_openWorkspaceFile(path));
          } else if (isDeleteShortcut(keyboardEvent)) {
            keyboardEvent.preventDefault();
            _confirmDelete(path);
          }
        },
      },
      children: [
        _fileIcon(component.node.resource.basename),
        span(classes: 'file-tree-name', [
          .text(component.node.resource.basename),
        ]),
      ],
    );
  }

  Future<void> _openWorkspaceFile(String path) async {
    try {
      await component.actions.openWorkspaceFile(path);
      component.onFileOpened?.call();
    } catch (_) {
      // The tab model has already reported the load failure.
    }
  }

  void _showContextMenu(
    String path, {
    required FileTreeCoordinates coordinates,
    required bool openable,
  }) {
    final menu = component.contextMenu;
    if (menu == null) {
      return;
    }
    component.actions.clearOperationError();
    component.onSelect(path);
    menu.show(
      coordinates.x,
      coordinates.y,
      _buildContextMenuItems(path, openable: openable),
    );
  }

  List<ContextMenuEntry> _buildContextMenuItems(
    String path, {
    required bool openable,
  }) {
    return [
      if (openable)
        ContextMenuItem(
          label: 'Open',
          onPressed: () {
            unawaited(_openWorkspaceFile(path));
          },
        ),
      ContextMenuItem(
        label: 'Rename',
        onPressed: () {
          setState(() {
            _isRenaming = true;
          });
        },
      ),
      deleteEntryMenuItem(onPressed: () => _confirmDelete(path)),
      const ContextMenuDivider(),
      ContextMenuItem(
        label: 'Copy path',
        onPressed: () {
          unawaited(
            web.window.navigator.clipboard.writeText(path).toDart.catchError((Object? _) => null),
          );
        },
      ),
    ];
  }

  void _confirmDelete(String path) {
    final dirty = component.state.dirtyEntries.contains(path);
    final message = dirty
        ? 'Delete "$path"? Its unsaved editor changes will be lost.'
        : 'Delete "$path"? This cannot be undone.';
    confirmDeleteFileTreeRow(
      path: path,
      message: message,
      delete: component.actions.deleteFile,
      confirmDelete: component.confirmDelete,
    );
  }

  static const _dartFileIcon = img(
    src: 'images/dart-192.svg',
    alt: '',
    classes: 'file-tree-icon file-icon-dart',
    attributes: {
      'aria-hidden': 'true',
      'draggable': 'false',
      'width': '12',
      'height': '12',
      'data-testid': FileTreeTestIds.dartFileIcon,
    },
  );

  Component _fileIcon(String fileName) {
    final lowerName = fileName.toLowerCase();
    if (lowerName.endsWith('.dart')) {
      return _dartFileIcon;
    }
    final isYaml = lowerName.endsWith('.yaml') || lowerName.endsWith('.yml');
    return FileIcon.forFile(
      fileName,
      classes: isYaml ? 'file-tree-icon file-icon-yaml' : 'file-tree-icon file-icon',
      attributes: {
        'aria-hidden': 'true',
        'width': '12',
        'height': '12',
        'data-testid': isYaml ? FileTreeTestIds.yamlFileIcon : FileTreeTestIds.fileIcon,
      },
    );
  }
}
