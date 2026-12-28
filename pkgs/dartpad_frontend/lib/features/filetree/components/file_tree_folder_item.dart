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
import '../../shared/icons.dart';
import '../file_tree_models.dart';
import 'file_tree_delete.dart';
import 'file_tree_file_item.dart';
import 'file_tree_input_item.dart';
import 'file_tree_row.dart';

/// A request to expand every folder that is or contains `path`.
///
/// A new `id` makes the same `path` reveal its folders again, for example
/// after the user collapsed one of them.
typedef FileTreeRevealRequest = ({String path, int id});

/// A stateful item representing a folder node.
class FileTreeFolderItem extends StatefulComponent {
  const FileTreeFolderItem({
    required this.node,
    required this.depth,
    required this.state,
    required this.actions,
    this.onFileOpened,
    required this.selectedPath,
    required this.onSelect,
    this.creatingInFolder,
    this.creatingEntry,
    required this.onConfirmCreate,
    required this.onCancelCreate,
    this.confirmDelete,
    this.contextMenu,
    required this.onStartCreate,
    required this.onStartAddFile,
    required this.revealRequest,
    super.key,
  });

  /// The folder node that this item represents.
  final FileTreeFolderNode node;

  /// The depth of this item in the file tree, used to determine indentation.
  final int depth;

  /// The current state of the file tree.
  final FileTreeState state;

  /// The actions available for file tree manipulation.
  final FileTreeActions actions;

  /// Called after opening a file in this subtree.
  final VoidCallback? onFileOpened;

  /// The path of the currently selected node, if any.
  final String? selectedPath;

  /// Callback when this folder item is selected.
  final void Function(String path) onSelect;

  /// The path of the folder in which a new entry is being created, if any.
  final String? creatingInFolder;

  /// The kind of entry (file or folder) being created, if any.
  final FileTreeEntryKind? creatingEntry;

  /// Callback when creation of a new entry is confirmed with a name.
  final void Function(String name) onConfirmCreate;

  /// Callback when creation of a new entry is cancelled.
  final void Function() onCancelCreate;

  /// Optional callback to confirm deletion of this folder and its contents.
  final bool Function(String message)? confirmDelete;

  /// The context menu controller used to show right-click menus.
  final ContextMenuController? contextMenu;

  /// Callback to initiate entry creation inside this folder.
  final void Function(String folderPath, FileTreeEntryKind kind) onStartCreate;

  /// Callback to open the file picker for a file to add inside this folder.
  final void Function(String folderPath) onStartAddFile;

  /// The latest request to expand the folders on the way to a path.
  final FileTreeRevealRequest revealRequest;

  @override
  State<FileTreeFolderItem> createState() => _FileTreeFolderItemState();
}

class _FileTreeFolderItemState extends State<FileTreeFolderItem> {
  final _folderKey = GlobalNodeKey<web.HTMLElement>();
  bool _isCollapsed = false;
  bool _isRenaming = false;

  @override
  void initState() {
    super.initState();
    final expectedLibPath = joinWorkspacePath(
      component.state.focusedPath,
      'lib',
    );
    _isCollapsed = component.node.resource.path != expectedLibPath && !_isRevealed && !_containsActiveFile;
  }

  /// Whether the active file lies inside this folder.
  ///
  /// A folder that remounts after an ancestor was collapsed only sees the
  /// latest reveal request, which may point elsewhere, so it also checks the
  /// active file to stay open on the way to it.
  bool get _containsActiveFile {
    final folderPath = component.node.resource.path;
    final activeFile = component.state.activeFile;
    return folderPath.isNotEmpty && activeFile != folderPath && isWithinWorkspaceFolder(activeFile, folderPath);
  }

  /// Whether [FileTreeFolderItem.revealRequest] targets this folder or a path inside it.
  bool get _isRevealed => isWithinWorkspaceFolder(component.revealRequest.path, component.node.resource.path);

  void _toggleCollapsed() {
    setState(() {
      _isCollapsed = !_isCollapsed;
    });
    if (_isCollapsed) {
      _scrollTopIntoView();
    }
  }

  @override
  void didUpdateComponent(FileTreeFolderItem oldComponent) {
    super.didUpdateComponent(oldComponent);
    if (component.revealRequest != oldComponent.revealRequest && _isRevealed) {
      _isCollapsed = false;
    }
  }

  void _scrollTopIntoView() {
    unawaited(
      Future<void>.delayed(Duration.zero, () {
        final node = _folderKey.currentNode;
        if (node != null) {
          scrollFileTreeRowIntoView(node, depth: component.depth);
        }
      }),
    );
  }

  FileTreeInputItem _creationInput(String path, FileTreeEntryKind kind) {
    const iconAttributes = {
      'aria-hidden': 'true',
      'width': '12',
      'height': '12',
    };
    final isFolder = kind == FileTreeEntryKind.folder;
    return FileTreeInputItem(
      key: ValueKey('create-${kind.name}-$path'),
      creationTarget: path,
      creationKind: kind,
      active: component.creatingEntry == kind && component.creatingInFolder == path,
      depth: component.depth + 1,
      showDisclosureSpacer: isFolder,
      icon: switch (kind) {
        FileTreeEntryKind.folder => const FileIcon(
          'seti:folder',
          classes: 'file-tree-icon folder-icon',
          attributes: iconAttributes,
        ),
        FileTreeEntryKind.file => const FileIcon(
          'seti:default',
          classes: 'file-tree-icon file-icon',
          attributes: iconAttributes,
        ),
      },
      confirmOnBlur: true,
      checkConflict: (name) {
        final targetPath = path.isEmpty ? name : '$path/$name';
        if (component.state.root.exists(targetPath)) {
          return 'A ${isFolder ? 'folder' : 'file'} already exists at "$targetPath".';
        }
        return null;
      },
      onConfirm: component.onConfirmCreate,
      onCancel: component.onCancelCreate,
    );
  }

  @override
  Component build(BuildContext context) {
    final path = component.node.resource.path;
    final selected = component.selectedPath == path;
    // File tree rows which can hold input fields should prepare them
    final shouldPrepareCreation =
        selected ||
        (component.selectedPath != null && parentWorkspacePath(component.selectedPath!) == path) ||
        component.creatingInFolder == path;

    if (_isRenaming) {
      return FileTreeInputItem(
        initialValue: component.node.resource.basename,
        depth: component.depth,
        showDisclosureSpacer: true,
        icon: const FileIcon(
          'seti:folder',
          classes: 'file-tree-icon folder-icon',
          attributes: {'aria-hidden': 'true', 'width': '12', 'height': '12'},
        ),
        checkConflict: (newName) => component.state.checkFileTreeConflict(
          currentPath: path,
          newName: newName,
        ),
        onConfirm: (newName) async {
          setState(() {
            _isRenaming = false;
          });
          final newPath = joinWorkspacePath(parentWorkspacePath(path), newName);
          await component.actions.renameFolder(path, newName);
          component.onSelect(newPath);
        },
        onCancel: () {
          setState(() {
            _isRenaming = false;
          });
        },
      );
    }

    final dim = component.node.isIgnored;

    final folderRow = FileTreeRow(
      depth: component.depth,
      classes: [
        'file-tree-item folder',
        if (selected) 'selected',
        if (dim) 'dim',
      ].join(' '),
      path: path,
      isDraggable: !component.state.busy,
      onContextMenu: component.contextMenu == null
          ? null
          : (coordinates) => _showContextMenu(path, coordinates: coordinates),
      attributes: {
        'title': path,
        'tabindex': '0',
        'role': 'treeitem',
        'aria-expanded': _isCollapsed ? 'false' : 'true',
      },
      events: {
        'click': (web.Event event) {
          event.stopPropagation();
          component.onSelect(path);
          _toggleCollapsed();
        },
        'keydown': (web.Event event) {
          final keyboardEvent = event as web.KeyboardEvent;
          if (keyboardEvent.key == 'Enter' || keyboardEvent.key == ' ') {
            setState(() {
              _isCollapsed = !_isCollapsed;
            });
          } else if (isDeleteShortcut(keyboardEvent)) {
            keyboardEvent.preventDefault();
            _confirmDelete(path);
          }
        },
      },
      children: [
        button(
          classes: 'file-tree-disclosure',
          attributes: {
            'title': _isCollapsed ? 'Expand' : 'Collapse',
            'aria-label': _isCollapsed ? 'Expand $path' : 'Collapse $path',
          },
          events: {
            'click': (web.Event event) {
              event.stopPropagation();
              _toggleCollapsed();
            },
          },
          [
            if (component.node.children.any((child) => !child.isIgnored))
              Icon(_isCollapsed ? 'chevron_right' : 'expand_more', size: 16),
          ],
        ),
        const FileIcon(
          'seti:folder',
          classes: 'file-tree-icon folder-icon',
          attributes: {'aria-hidden': 'true', 'width': '12', 'height': '12'},
        ),
        span(classes: 'file-tree-name', [
          .text(component.node.resource.basename),
        ]),
      ],
    );

    return FileTreeRow(
      key: _folderKey,
      depth: component.depth,
      classes: 'file-tree-folder',
      path: path,
      onDrop: component.state.busy
          ? null
          : (sourcePath) {
              if (sourcePath != path) {
                // Expand the folder so the moved entry is visible where it
                // landed. A collapsed folder gives no feedback that the drop
                // went where the user intended.
                if (_isCollapsed) {
                  setState(() {
                    _isCollapsed = false;
                  });
                }
                unawaited(component.actions.moveEntry(sourcePath, path));
              }
            },
      children: [
        folderRow,
        div(classes: 'file-tree-folder-children', [
          if (shouldPrepareCreation) ...[
            _creationInput(path, FileTreeEntryKind.folder),
            _creationInput(path, FileTreeEntryKind.file),
          ],
          if (!_isCollapsed) ...[
            ...component.node.children.whereType<FileTreeFolderNode>().where((child) => !child.isIgnored).map((child) {
              return FileTreeFolderItem(
                key: ValueKey('folder-${child.resource.path}'),
                node: child,
                depth: component.depth + 1,
                state: component.state,
                actions: component.actions,
                onFileOpened: component.onFileOpened,
                selectedPath: component.selectedPath,
                onSelect: component.onSelect,
                creatingInFolder: component.creatingInFolder,
                creatingEntry: component.creatingEntry,
                onConfirmCreate: component.onConfirmCreate,
                onCancelCreate: component.onCancelCreate,
                confirmDelete: component.confirmDelete,
                contextMenu: component.contextMenu,
                onStartCreate: component.onStartCreate,
                onStartAddFile: component.onStartAddFile,
                revealRequest: component.revealRequest,
              );
            }),
            ...component.node.children.whereType<FileTreeFileNode>().where((child) => !child.isIgnored).map((child) {
              return FileTreeFileItem(
                key: ValueKey('file-${child.resource.path}'),
                node: child,
                depth: component.depth + 1,
                state: component.state,
                actions: component.actions,
                onFileOpened: component.onFileOpened,
                selectedPath: component.selectedPath,
                isCreating: component.creatingEntry != null,
                onSelect: component.onSelect,
                confirmDelete: component.confirmDelete,
                contextMenu: component.contextMenu,
              );
            }),
          ],
        ]),
      ],
    );
  }

  void _confirmDelete(String path) {
    final dirty = component.state.dirtyEntries.contains(path);
    final message = dirty
        ? 'Delete "$path" and all of its contents? Unsaved editor changes inside it will be lost.'
        : 'Delete "$path" and all of its contents? This cannot be undone.';
    confirmDeleteFileTreeRow(
      path: path,
      message: message,
      delete: component.actions.deleteFolder,
      confirmDelete: component.confirmDelete,
    );
  }

  void _showContextMenu(
    String path, {
    required FileTreeCoordinates coordinates,
  }) {
    final menu = component.contextMenu;
    if (menu == null) {
      return;
    }
    component.onSelect(path);
    menu.show(coordinates.x, coordinates.y, _buildContextMenuItems(path));
  }

  List<ContextMenuEntry> _buildContextMenuItems(String path) {
    return [
      ContextMenuItem(
        label: 'New file',
        disabled: component.state.busy,
        onPressed: () {
          component.onStartCreate(path, FileTreeEntryKind.file);
        },
      ),
      ContextMenuItem(
        label: 'New folder',
        disabled: component.state.busy,
        onPressed: () {
          component.onStartCreate(path, FileTreeEntryKind.folder);
        },
      ),
      ContextMenuItem(
        label: 'Add from device…',
        disabled: component.state.busy,
        onPressed: () {
          component.onStartAddFile(path);
        },
      ),
      const ContextMenuDivider(),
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
        label: 'Use as root',
        disabled: component.state.busy,
        onPressed: () {
          component.actions.focusPath(path);
        },
      ),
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
}
