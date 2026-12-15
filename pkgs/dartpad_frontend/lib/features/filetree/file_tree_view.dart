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

import '../../app_styles.dart';
import '../shared/components/container_style_rule.dart';
import '../shared/components/context_menu.dart';
import '../shared/components/dropdown_menu.dart';
import '../shared/components/icon_button.dart';
import '../shared/components/split_panel.dart';
import '../shared/icons.dart';
import 'components/file_tree_file_item.dart';
import 'components/file_tree_folder_item.dart';
import 'components/file_tree_input_item.dart';
import 'file_tree_models.dart';

/// Renders an interactive tree of workspace files and folders.
final class FileTreeView extends StatefulComponent {
  /// Creates a file tree from the immutable [state] and [actions].
  ///
  /// [confirmDelete] can override the browser confirmation dialog, for
  /// example in tests.
  const FileTreeView({
    required this.state,
    required this.actions,
    this.onFileOpened,
    this.confirmDelete,
    this.contextMenu,
    super.key,
  });

  /// The file-tree state to render.
  final FileTreeState state;

  /// The actions invoked in response to user interaction.
  final FileTreeActions actions;

  /// Called after a file has successfully opened or been created from the tree.
  final VoidCallback? onFileOpened;

  /// An optional callback used to confirm destructive operations.
  final bool Function(String message)? confirmDelete;

  /// The context menu controller used to show right-click menus.
  final ContextMenuController? contextMenu;

  @override
  State<FileTreeView> createState() => _FileTreeViewInternalState();

  @css
  static List<StyleRule> get styles => _FileTreeViewInternalState.styles;
}

final class _FileTreeViewInternalState extends State<FileTreeView> {
  String? _selectedPath;
  String? _creatingInFolder;
  FileTreeEntryKind? _creatingEntry;
  bool _isRootDropTarget = false;
  int _dragEnterCount = 0;
  final _treeKey = GlobalNodeKey<web.HTMLElement>();
  final _fileInputKey = GlobalNodeKey<web.HTMLInputElement>();
  String? _addFileTargetFolder;

  @override
  void didUpdateComponent(FileTreeView oldComponent) {
    super.didUpdateComponent(oldComponent);
    if (component.state.activeFile != oldComponent.state.activeFile) {
      if (_selectedPath != component.state.activeFile) {
        _selectedPath = null;
      }
    }
  }

  /// The folder that the header menu creates new entries in.
  ///
  /// Mirrors what the folder context menu does: a selected folder receives the
  /// entry directly, a selected file contributes its parent folder, and with
  /// nothing selected the entry is created in the tree root.
  String get _createTargetFolder {
    final selectedPath = _selectedPath;
    final root = component.state.root;
    if (selectedPath == null || !root.exists(selectedPath)) {
      return component.state.focusedPath;
    }
    if (root.isFolder(selectedPath)) {
      return selectedPath;
    }
    return parentWorkspacePath(selectedPath);
  }

  void _startCreate(FileTreeEntryKind kind, String folderPath) {
    FileTreeInputItem.focusPreparedCreation(_treeKey.currentNode, folderPath: folderPath, kind: kind);
    setState(() {
      _creatingEntry = kind;
      _creatingInFolder = folderPath;
      _selectedPath = null;
    });
  }

  void _startCreateFile() => _startCreate(FileTreeEntryKind.file, _createTargetFolder);

  void _startCreateFolder() => _startCreate(FileTreeEntryKind.folder, _createTargetFolder);

  /// Opens the browser file picker for a file to add to [folderPath].
  void _startAddFile(String folderPath) {
    _addFileTargetFolder = folderPath;
    _fileInputKey.currentNode?.click();
  }

  Future<void> _handleFilesPicked(List<web.File> files) async {
    final parentPath = _addFileTargetFolder;
    _addFileTargetFolder = null;
    // Reset the input so picking the same file again fires another change.
    _fileInputKey.currentNode?.value = '';
    if (parentPath == null || files.isEmpty) {
      return;
    }
    final file = files.first;
    final result = await component.actions.addFile(
      parentPath,
      file.name,
      file.size,
      () async => (await file.arrayBuffer().toDart).toDart.asUint8List(),
    );
    if (!mounted) {
      return;
    }
    // Select the new row only once it exists, so a rejected file keeps the
    // current selection and the next add targets the same folder.
    if (result != FileActionResult.failed) {
      setState(() {
        _selectedPath = joinWorkspacePath(parentPath, file.name);
      });
    }
    if (result == FileActionResult.opened) {
      component.onFileOpened?.call();
    }
  }

  void _startCreateFileInRoot() => _startCreate(FileTreeEntryKind.file, component.state.focusedPath);

  void _startCreateFolderInRoot() => _startCreate(FileTreeEntryKind.folder, component.state.focusedPath);

  @override
  Component build(BuildContext context) {
    final panel = SplitPanel.of(context);
    if (panel?.isPanelCollapsed ?? false) {
      return aside(classes: 'file-tree-rail', [
        IconButton(
          tooltip: 'Show file tree',
          label: 'Show file tree',
          icon: 'folder_open',
          iconSize: 18,
          onClick: (_) => panel?.expand(),
        ),
      ]);
    }

    final state = component.state;
    final actions = component.actions;
    final showCollapse = panel != null && panel.canCollapse;

    return aside(classes: 'file-tree', [
      div(classes: 'file-tree-header', [
        const span(classes: 'file-tree-title', [.text('Explorer')]),
        div(classes: 'file-tree-header-buttons', [
          DropdownMenu(
            disabled: state.busy,
            trigger: button(
              classes: 'file-tree-add-button',
              attributes: {
                'title': 'New file or folder',
                'aria-label': 'New file or folder',
                if (state.busy) 'disabled': 'true',
              },
              [const Icon('add', size: 16)],
            ),
            items: [
              DropdownMenuItem(
                label: 'New File',
                onPressed: _startCreateFile,
              ),
              DropdownMenuItem(
                label: 'New Folder',
                onPressed: _startCreateFolder,
              ),
              DropdownMenuItem(
                label: 'Add from Device…',
                onPressed: () => _startAddFile(_createTargetFolder),
              ),
            ],
          ),
          input(
            key: _fileInputKey,
            classes: 'file-tree-file-input',
            attributes: {
              'type': 'file',
              'hidden': '',
            },
            events: events<List<web.File>>(onChange: _handleFilesPicked),
          ),
          if (showCollapse)
            button(
              classes: 'file-tree-collapse-button',
              attributes: const {
                'title': 'Hide file tree',
                'aria-label': 'Hide file tree',
              },
              onClick: panel.collapse,
              [const Icon('chevron_left', size: 16)],
            ),
        ]),
      ]),
      if (state.operationError case final error?)
        _FileTreeError(
          key: ValueKey('error-${state.operationErrorId}'),
          id: state.operationErrorId,
          message: error,
          onDismiss: actions.dismissOperationError,
        ),
      div(
        key: _treeKey,
        classes: [
          'file-tree-list',
          if (state.busy) 'busy',
          if (_isRootDropTarget) 'drop-target',
        ].join(' '),
        attributes: {'role': 'tree', 'aria-label': 'Project files'},
        events: {
          'click': (_) {
            setState(() {
              _selectedPath = null;
            });
            actions.clearOperationError();
          },
          'dragover': (event) {
            event.preventDefault();
          },
          'dragenter': (event) {
            event.preventDefault();
            _dragEnterCount++;
            if (!_isRootDropTarget) {
              setState(() {
                _isRootDropTarget = true;
              });
            }
          },
          'dragleave': (event) {
            _dragEnterCount--;
            if (_dragEnterCount <= 0) {
              _dragEnterCount = 0;
              if (_isRootDropTarget) {
                setState(() {
                  _isRootDropTarget = false;
                });
              }
            }
          },
          'drop': (event) {
            event.preventDefault();
            _dragEnterCount = 0;
            setState(() {
              _isRootDropTarget = false;
            });
            final dragEvent = event as web.DragEvent;
            final sourcePath = dragEvent.dataTransfer?.getData('text/plain');
            if (sourcePath != null && sourcePath.isNotEmpty) {
              unawaited(actions.moveEntry(sourcePath, state.focusedPath));
            }
          },
          'contextmenu': _handleContextMenu,
        },
        [
          FileTreeInputItem(
            creationTarget: state.focusedPath,
            active: _creatingEntry != null && _creatingInFolder == state.focusedPath,
            placeholder: _creatingEntry == FileTreeEntryKind.folder ? 'folder' : 'file',
            depth: 0,
            showDisclosureSpacer: _creatingEntry == FileTreeEntryKind.folder,
            icon: _creatingEntry == FileTreeEntryKind.folder
                ? const FileIcon(
                    'seti:folder',
                    classes: 'file-tree-icon folder-icon',
                    attributes: {'width': '12', 'height': '12'},
                  )
                : const FileIcon(
                    'seti:default',
                    classes: 'file-tree-icon file-icon',
                    attributes: {'width': '12', 'height': '12'},
                  ),
            confirmOnBlur: true,
            checkConflict: (name) {
              final targetPath = state.focusedPath.isEmpty ? name : '${state.focusedPath}/$name';
              if (state.root.exists(targetPath)) {
                return 'A file or folder already exists at "$targetPath".';
              }
              return null;
            },
            onConfirm: (name) async {
              final kind = _creatingEntry!;
              final targetPath = state.focusedPath.isEmpty ? name : '${state.focusedPath}/$name';
              setState(() {
                _creatingEntry = null;
                _creatingInFolder = null;
                _selectedPath = targetPath;
              });
              if (kind == FileTreeEntryKind.folder) {
                await actions.createFolder(state.focusedPath, name);
              } else {
                if (await actions.createFile(state.focusedPath, name) == FileActionResult.opened && mounted) {
                  component.onFileOpened?.call();
                }
              }
            },
            onCancel: () {
              setState(() {
                _creatingEntry = null;
                _creatingInFolder = null;
              });
            },
          ),
          ...state.root.children.where((child) => !child.isIgnored).map((child) {
            if (child is FileTreeFolderNode) {
              return FileTreeFolderItem(
                key: ValueKey('folder-${child.resource.path}'),
                node: child,
                depth: 0,
                state: state,
                actions: actions,
                onFileOpened: component.onFileOpened,
                selectedPath: _selectedPath,
                onSelect: (selectedPath) {
                  setState(() {
                    _selectedPath = selectedPath;
                  });
                },
                creatingInFolder: _creatingInFolder,
                creatingEntry: _creatingEntry,
                contextMenu: component.contextMenu,
                onStartCreate: (folderPath, kind) {
                  _startCreate(kind, folderPath);
                },
                onStartAddFile: _startAddFile,
                onConfirmCreate: (name) async {
                  final parentPath = _creatingInFolder!;
                  final kind = _creatingEntry!;
                  final targetPath = parentPath.isEmpty ? name : '$parentPath/$name';
                  setState(() {
                    _creatingEntry = null;
                    _creatingInFolder = null;
                    _selectedPath = targetPath;
                  });
                  if (kind == FileTreeEntryKind.folder) {
                    await actions.createFolder(parentPath, name);
                  } else {
                    if (await actions.createFile(parentPath, name) == FileActionResult.opened && mounted) {
                      component.onFileOpened?.call();
                    }
                  }
                },
                onCancelCreate: () {
                  setState(() {
                    _creatingEntry = null;
                    _creatingInFolder = null;
                  });
                },
                confirmDelete: component.confirmDelete,
              );
            } else {
              return FileTreeFileItem(
                key: ValueKey('file-${child.resource.path}'),
                node: child as FileTreeFileNode,
                depth: 0,
                state: state,
                actions: actions,
                onFileOpened: component.onFileOpened,
                selectedPath: _selectedPath,
                isCreating: _creatingEntry != null,
                onSelect: (selectedPath) {
                  setState(() {
                    _selectedPath = selectedPath;
                  });
                },
                contextMenu: component.contextMenu,
                confirmDelete: component.confirmDelete,
              );
            }
          }),
        ],
      ),
    ]);
  }

  void _handleContextMenu(web.Event event) {
    final menu = component.contextMenu;
    if (menu == null) {
      return;
    }
    final mouseEvent = event as web.MouseEvent;
    final target = mouseEvent.target as web.Element?;
    if (target?.closest('.file-tree-item') != null) {
      return;
    }
    event.preventDefault();
    event.stopPropagation();
    menu.show(
      mouseEvent.clientX.toDouble(),
      mouseEvent.clientY.toDouble(),
      _buildContextMenuItems(),
    );
  }

  List<ContextMenuEntry> _buildContextMenuItems() {
    final state = component.state;
    return [
      // Right-clicking the empty tree background always targets the root,
      // regardless of which entry happens to be selected.
      ContextMenuItem(
        label: 'New file',
        disabled: state.busy,
        onPressed: _startCreateFileInRoot,
      ),
      ContextMenuItem(
        label: 'New folder',
        disabled: state.busy,
        onPressed: _startCreateFolderInRoot,
      ),
      ContextMenuItem(
        label: 'Add from device…',
        disabled: state.busy,
        onPressed: () => _startAddFile(state.focusedPath),
      ),
    ];
  }

  static List<StyleRule> get styles => [
    css.keyframes('file-tree-error-fade-out', {
      '100%': const Styles(opacity: 0),
    }),
    css('.file-tree-rail').styles(
      display: .flex,
      width: 36.px,
      minWidth: 36.px,
      padding: .only(top: 8.px),
      border: .only(
        right: .solid(color: colorBorder, width: 2.px),
      ),
      flexDirection: .column,
      alignItems: .center,
      flex: const .shrink(0),
      backgroundColor: colorSurface,
    ),
    css('.file-tree', [
      css('&').styles(
        display: .flex,
        height: 100.percent,
        minWidth: 100.px,
        minHeight: .zero,
        overflow: .visible,
        flexDirection: .column,
        backgroundColor: colorContainer,
        raw: {'container-type': 'inline-size'},
      ),
      css('.file-tree-header').styles(
        display: .flex,
        position: const .relative(),
        zIndex: const ZIndex(105),
        height: paneHeaderHeight,
        minHeight: paneHeaderHeight,
        padding: .symmetric(horizontal: 10.px),
        boxSizing: .borderBox,
        border: .only(
          bottom: .solid(color: colorBorder, width: 2.px),
        ),
        justifyContent: .spaceBetween,
        alignItems: .center,
        backgroundColor: colorSurface,
      ),
      css('.file-tree-header-buttons').styles(
        display: .flex,
        alignItems: .center,
        gap: .all(2.px),
      ),
      css('.file-tree-title').styles(
        color: colorOnSurface,
        fontSize: 11.px,
        fontWeight: FontWeight.w600,
        textTransform: .upperCase,
        letterSpacing: 0.7.px,
      ),
      css('.file-tree-collapse-button, .file-tree-add-button, .file-tree-disclosure').styles(
        display: .flex,
        padding: .zero,
        border: .none,
        radius: .circular(4.px),
        cursor: .pointer,
        justifyContent: .center,
        alignItems: .center,
        color: colorOnSurface,
        backgroundColor: Colors.transparent,
      ),
      css('.file-tree-collapse-button, .file-tree-add-button').styles(width: 24.px, height: 24.px),
      css('.file-tree-collapse-button:hover, .file-tree-add-button:hover, .file-tree-disclosure:hover').styles(
        backgroundColor: colorButtonHover,
      ),
      css('.file-tree-add-button:disabled').styles(
        opacity: 0.45,
        cursor: .defaultCursor,
      ),

      css('.file-tree-list', [
        css('&').styles(
          minHeight: .zero,
          padding: .symmetric(horizontal: 4.px),
          overflow: .auto,
          flex: const Flex(grow: 1, basis: .zero),
        ),
        css('&.drop-target').styles(
          border: .none,
          outline: const Outline(style: .none),
          backgroundColor: const Color('#333333'),
        ),

        css('&.drop-target .file-tree-item').styles(
          backgroundColor: const Color('#333333'),
        ),
        css('&.busy').styles(cursor: .progress),
      ]),

      css('.file-tree-item', [
        css('&').styles(
          display: .flex,
          height: 25.px,
          padding: .only(
            left: const Unit.expression('calc(4px + var(--tree-depth) * 20px)'),
            right: 5.px,
          ),
          radius: .circular(6.px),
          outline: const Outline(style: .none),
          cursor: .pointer,
          userSelect: .none,
          alignItems: .center,
          gap: .all(4.px),
          color: colorOnContainer,
          fontFamily: monospaceFontFamily,
          fontSize: 12.px,
          backgroundColor: colorContainer,
        ),

        css('&:hover').styles(
          backgroundColor: colorContainer.highlight(colorOnContainer, 0.05),
        ),
        css('&:focus-visible').styles(
          outline: Outline(
            color: colorDartDarkBlue,
            style: .solid,
            width: OutlineWidth(1.px),
            offset: (-1).px,
          ),
        ),
        css('&.active, &.selected').styles(
          color: colorOnContainer,
          backgroundColor: colorContainer.highlight(colorOnContainer, 0.1),
        ),
        css('&.dim .file-tree-name').styles(
          opacity: 0.4,
        ),
        css('&.folder').styles(
          position: const .sticky(
            top: .expression('calc(var(--tree-depth) * 25px)'),
          ),
          raw: {'z-index': 'calc(100 - var(--tree-depth))'},
        ),

        css('&.dragging').styles(opacity: 0.45),
        css('&.binary').styles(opacity: 0.58, cursor: .defaultCursor),
      ]),

      css('.file-tree-folder').styles(position: const .relative()),
      css('.file-tree-folder.drop-target').styles(
        border: .none,
        outline: const Outline(style: .none),
        backgroundColor: colorContainer.highlight(colorOnContainer, 0.2),
      ),
      css('.file-tree-folder.drop-target .file-tree-item').styles(
        backgroundColor: colorContainer.highlight(colorOnContainer, 0.2),
      ),
      css('.file-tree-folder.drop-target > .file-tree-item *').styles(
        pointerEvents: .none,
      ),
      css('.file-tree-disclosure').styles(
        width: 16.px,
        height: 20.px,
        flex: const .shrink(0),
        fontSize: 16.px,
      ),
      css('.file-tree-disclosure.spacer').styles(pointerEvents: .none),
      css('.file-tree-icon').styles(
        width: 12.px,
        height: 12.px,
        margin: .symmetric(horizontal: 2.px),
        flex: const .shrink(0),
        color: colorOnSurface,
        raw: const {'vertical-align': 'middle'},
      ),
      css('.file-tree-icon.file-icon-yaml').styles(color: const Color('#c586c0')),
      css('.file-tree-name').styles(
        minWidth: .zero,
        overflow: .hidden,
        flex: const Flex(grow: 1, basis: .zero),
        textOverflow: .ellipsis,
        whiteSpace: .noWrap,
      ),
      css('.file-tree-input-wrapper').styles(
        position: const .relative(),
        raw: const {'z-index': '150'},
      ),
      css('.file-tree-input-container').styles(
        display: .flex,
        position: const .relative(),
        minWidth: .zero,
        flex: const Flex(grow: 1, basis: .zero),
      ),
      css('.file-tree-input, .file-tree-input-prepared').styles(
        width: 100.percent,
        height: 20.px,
        minWidth: .zero,
        padding: .symmetric(horizontal: 4.px),
        boxSizing: .borderBox,
        border: .all(color: colorBorder, width: 1.px),
        radius: .circular(2.px),
        outline: const Outline(style: .none),
        color: colorOnContainer,
        fontFamily: monospaceFontFamily,
        fontSize: 1.em,
        backgroundColor: colorContainer,
      ),
      css('.file-tree-input.invalid').styles(
        border: .all(color: colorError, width: 1.px),
      ),
      css('.file-tree-error').styles(
        padding: .symmetric(horizontal: 8.px, vertical: 5.px),
        animation: const Animation(
          name: 'file-tree-error-fade-out',
          duration: operationErrorFadeDuration,
          delay: operationErrorDismissDelay,
          curve: .easeOut,
          fillMode: .forwards,
        ),
        color: colorError,
        fontSize: 11.px,
        backgroundColor: colorErrorSurface,
      ),
      css('.file-tree-validation').styles(
        position: const .absolute(
          top: Unit.expression('calc(100% - 1px)'),
          left: .zero,
          right: .zero,
        ),
        zIndex: const ZIndex(20),
        padding: .symmetric(horizontal: 6.px, vertical: 4.px),
        margin: .zero,
        boxSizing: .borderBox,
        border: .all(color: colorError, width: 1.px),
        radius: .only(bottomLeft: .circular(2.px), bottomRight: .circular(2.px)),
        color: colorOnContainer,
        fontSize: 11.px,
        backgroundColor: colorErrorSurface,
        raw: const {'line-height': '1.3', 'word-break': 'break-word'},
      ),
    ]),
    // In a narrow tree the add menu no longer fits left of the "+" button, so
    // it anchors to the tree's left edge and opens over the editor instead.
    ContainerStyleRule('(max-width: 191px)', [
      css('.file-tree-header .dropdown-menu-anchor').styles(raw: {'position': 'static'}),
      css('.file-tree-header .dropdown-menu-panel').styles(raw: {'left': '0', 'right': 'auto'}),
    ]),
  ];
}

/// An operation error that is dismissed once the file tree stops showing it.
///
/// The tree stops showing the error when the element is removed, for example
/// when the tree collapses to its rail, or when it is no longer rendered, for
/// example when an ancestor sets `display: none`. Without this, the error
/// would come back with a restarted fade-out when the tree is shown again.
final class _FileTreeError extends StatefulComponent {
  const _FileTreeError({required this.id, required this.message, required this.onDismiss, super.key});

  final int id;
  final String message;
  final void Function(int id) onDismiss;

  @override
  State<_FileTreeError> createState() => _FileTreeErrorState();
}

final class _FileTreeErrorState extends State<_FileTreeError> {
  final _elementKey = GlobalNodeKey<web.HTMLElement>();
  web.ResizeObserver? _observer;

  @override
  void initState() {
    super.initState();
    context.binding.addPostFrameCallback(_observe);
  }

  /// Dismisses the error when the element collapses to no size, which is what
  /// happens when it stops being rendered.
  void _observe() {
    final element = _elementKey.currentNode;
    if (!mounted || element == null) {
      return;
    }
    _observer = web.ResizeObserver(
      (JSArray<web.ResizeObserverEntry> entries, web.ResizeObserver _) {
        final box = entries.toDart.last.contentRect;
        if (box.width == 0 && box.height == 0) {
          _dismiss();
        }
      }.toJS,
    )..observe(element);
  }

  void _dismiss() {
    final id = component.id;
    final onDismiss = component.onDismiss;
    // Deferred so the view model does not notify while the tree is building or
    // unmounting this element.
    scheduleMicrotask(() => onDismiss(id));
  }

  @override
  void dispose() {
    _observer?.disconnect();
    _dismiss();
    super.dispose();
  }

  @override
  Component build(BuildContext context) {
    return div(key: _elementKey, classes: 'file-tree-error', [.text(component.message)]);
  }
}
