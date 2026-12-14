// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:typed_data';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:jaspr/jaspr.dart';

import '../shared/supported_file_types.dart';
import '../shared/user_facing_errors.dart';
import 'file_tree_editor_delegate.dart';
import 'file_tree_models.dart';

/// Owns all mutable file-tree state and workspace mutations.
final class FileTreeViewModel extends ChangeNotifier {
  /// Creates a file-tree model for [workspace] and starts loading its entries.
  FileTreeViewModel({
    required this.tabs,
    required this.workspace,
    required String rootPath,
  }) : rootPath = normalizeWorkspacePath(rootPath),
       _focusedPath = normalizeWorkspacePath(rootPath),
       _fullRoot = FileTreeFolderNode(workspace.root.getFolder(normalizeWorkspacePath(rootPath))) {
    if (!_isWithinRoot(rootPath)) {
      throw ArgumentError.value(rootPath, 'rootPath', 'Must be a workspace-relative path.');
    }
    tabs.addListener(_handleTabsChanged);
    _workspaceSubscription = workspace.changeEvents.listen(_handleWorkspaceEvent);
    unawaited(refresh());
  }

  /// The fixed workspace-relative boundary of this tree
  final String rootPath;

  /// The editor integration used to coordinate file operations with open tabs.
  final FileTreeEditorDelegate tabs;

  /// The workspace whose resources are displayed and mutated.
  final WorkspaceResourceApi workspace;

  /// The language server client used to coordinate file rename refactorings.
  LanguageServerClient? languageServerClient;

  FileTreeFolderNode _fullRoot;
  String _focusedPath;
  StreamSubscription<WorkspaceChangeEvent>? _workspaceSubscription;
  Timer? _refreshDebounce;
  int _refreshGeneration = 0;
  bool _disposed = false;
  bool _busy = false;
  String? _operationError;
  int _operationErrorId = 0;
  Timer? _operationErrorTimer;

  FileTreeFolderNode get _focusedRoot {
    if (_focusedPath.isEmpty) {
      return _fullRoot;
    }
    return _fullRoot.findFolder(_focusedPath) ?? _fullRoot;
  }

  /// The current immutable state consumed by the file-tree view.
  FileTreeState get state => FileTreeState(
    root: _focusedRoot,
    activeFile: tabs.activeFile,
    operationError: _operationError,
    operationErrorId: _operationErrorId,
    busy: _busy,
    dirtyEntries: Set.unmodifiable(_pathsWithAncestors(tabs.dirtyFiles)),
    focusedPath: _focusedPath,
    rootPath: rootPath,
  );

  /// The actions that the file-tree view can invoke.
  FileTreeActions get actions => FileTreeActions(
    createFile: createFile,
    addFile: addFile,
    createFolder: createFolder,
    renameFile: renameFile,
    renameFolder: renameFolder,
    deleteFile: deleteFile,
    deleteFolder: deleteFolder,
    moveEntry: moveEntry,
    openWorkspaceFile: (path) async {
      if (_allowPath(path)) {
        await tabs.openWorkspaceFile(path);
      }
    },
    clearOperationError: clearOperationError,
    restartOperationErrorDismissal: restartOperationErrorDismissal,
    focusPath: focusPath,
  );

  /// Creates a file in the target folder and opens it if it can be shown in a
  /// tab.
  Future<FileActionResult> createFile(String parentPath, String name) async {
    final targetPath = joinWorkspacePath(parentPath, name);
    if (!_allowPath(parentPath) || !_allowPath(targetPath)) {
      return FileActionResult.failed;
    }
    var result = FileActionResult.failed;
    final succeeded = await _runMutation(() async {
      await workspace.ensureTargetAvailable(
        sourcePath: '',
        targetPath: targetPath,
      );
      final parent = workspace.root.getFolder(parentPath);
      await parent.getFile(name).writeContent('');
      await refresh();
      result = await _openIfSupported(targetPath);
    });
    return succeeded ? result : FileActionResult.failed;
  }

  /// Adds a file picked from the user's device to the target folder.
  ///
  /// The file is opened in a tab only if it is a text file or a previewable
  /// image. Other files are only added to the tree.
  ///
  /// [readBytes] is only called once the [size] and target path have been
  /// validated.
  Future<FileActionResult> addFile(
    String parentPath,
    String name,
    int size,
    Future<Uint8List> Function() readBytes,
  ) async {
    final targetPath = joinWorkspacePath(parentPath, name);
    if (!_allowPath(parentPath) || !_allowPath(targetPath)) {
      return FileActionResult.failed;
    }
    if (size > maxAddedFileBytes) {
      _setOperationError('File size too large, exceeds ${maxAddedFileBytes ~/ (1024 * 1024)} MB.');
      return FileActionResult.failed;
    }
    var result = FileActionResult.failed;
    final succeeded = await _runMutation(() async {
      await workspace.ensureTargetAvailable(
        sourcePath: '',
        targetPath: targetPath,
      );
      await workspace.writeFileFromBytes(targetPath, await readBytes());
      await refresh();
      try {
        result = await _openIfSupported(targetPath);
      } on FormatException {
        // The file is not text and has no preview, but the extension is not
        // known to be binary. It stays in the tree.
        result = FileActionResult.added;
        final dot = name.lastIndexOf('.');
        _setOperationError(
          dot == -1 ? 'Unsupported file type: "$name".' : 'Unsupported file type: ${name.substring(dot)}',
        );
      }
    });
    return succeeded ? result : FileActionResult.failed;
  }

  /// Opens the saved file at [path] in a tab if it is a text file or a
  /// previewable image.
  Future<FileActionResult> _openIfSupported(String path) async {
    if (!isSupportedFile(path)) {
      return FileActionResult.added;
    }
    await tabs.openWorkspaceFile(path);
    return FileActionResult.opened;
  }

  /// Creates a folder in the target folder.
  Future<void> createFolder(String parentPath, String name) async {
    final targetPath = joinWorkspacePath(parentPath, name);
    if (!_allowPath(parentPath) || !_allowPath(targetPath)) {
      return;
    }
    await _runMutation(() async {
      await workspace.ensureTargetAvailable(
        sourcePath: '',
        targetPath: targetPath,
      );
      final parent = workspace.root.getFolder(parentPath);
      await parent.getFolder(name).create();
      await refresh();
    });
  }

  /// Renames the file at [oldPath].
  Future<void> renameFile(String oldPath, String newName) async {
    final newPath = joinWorkspacePath(parentWorkspacePath(oldPath), newName);
    if (!_allowPath(oldPath) || !_allowPath(newPath)) {
      return;
    }
    if (newPath == oldPath) {
      return;
    }

    await _runMutation(() async {
      await _prepareRenameOrMove(oldPath, newPath, isFolder: false);
      await workspace.root.getFile(oldPath).rename(newName);
      await refresh();
    });
  }

  /// Renames the folder at [oldPath].
  Future<void> renameFolder(String oldPath, String newName) async {
    final newPath = joinWorkspacePath(parentWorkspacePath(oldPath), newName);
    if (!_allowPath(oldPath) || !_allowPath(newPath)) {
      return;
    }
    if (newPath == oldPath) {
      return;
    }

    await _runMutation(() async {
      await _prepareRenameOrMove(oldPath, newPath, isFolder: true);
      await workspace.root.getFolder(oldPath).rename(newName);
      await refresh();
    });
  }

  /// Deletes the file at [path].
  Future<void> deleteFile(String path) async {
    if (!_allowPath(path)) {
      return;
    }
    await _runMutation(() async {
      final file = workspace.root.getFile(path);
      if (await file.exists()) {
        await file.delete();
      }
      await refresh();
    });
  }

  /// Deletes the folder at [path] and its contents.
  Future<void> deleteFolder(String path) async {
    if (!_allowPath(path)) {
      return;
    }
    await _runMutation(() async {
      final folder = workspace.root.getFolder(path);
      if (await folder.exists()) {
        await folder.delete();
      }
      await refresh();
    });
  }

  /// Moves the entry into [targetFolderPath].
  Future<void> moveEntry(String sourcePath, String targetFolderPath) async {
    if (!_allowPath(sourcePath) || !_allowPath(targetFolderPath)) {
      return;
    }
    final newPath = joinWorkspacePath(
      targetFolderPath,
      basenameWorkspacePath(sourcePath),
    );
    if (newPath == sourcePath) {
      return;
    }

    await _runMutation(() async {
      final isFolder = await workspace.folderExist(sourcePath);
      if (isFolder && !_canMoveFolder(sourcePath, targetFolderPath)) {
        throw ArgumentError('A folder cannot be moved into itself.');
      }
      await _prepareRenameOrMove(sourcePath, newPath, isFolder: isFolder);
      final targetFolder = workspace.root.getFolder(targetFolderPath);
      if (!isFolder) {
        await workspace.root.getFile(sourcePath).moveTo(targetFolder);
      } else {
        await workspace.root.getFolder(sourcePath).moveTo(targetFolder);
      }
      await refresh();
    });
  }

  Future<void> _prepareRenameOrMove(
    String oldPath,
    String newPath, {
    required bool isFolder,
  }) async {
    await workspace.ensureTargetAvailable(
      sourcePath: oldPath,
      targetPath: newPath,
    );
    await tabs.saveAllTabs();
    try {
      // Only run Dart refactoring for renames that can affect Dart source code.
      final affectsDartSources = isFolder || (oldPath.endsWith('.dart') && newPath.endsWith('.dart'));
      if (languageServerClient case final lsp? when affectsDartSources) {
        await lsp.willRenameFiles(oldPath, newPath);
      }
    } catch (error) {
      if (!_isWillRenameResponseError(error)) {
        rethrow;
      }
      const message = 'Imports could not be updated automatically; continuing with the move.';
      tabs.reportWarning(message);
    }
  }

  bool _isWillRenameResponseError(Object error) {
    return error is StateError && error.toString().contains('workspace/willRenameFiles failed:');
  }

  bool _canMoveFolder(String folder, String targetFolder) {
    final source = normalizeWorkspacePath(folder);
    final target = normalizeWorkspacePath(targetFolder);
    return source.isNotEmpty && !isWithinWorkspaceFolder(target, source);
  }

  void clearOperationError() {
    _resetOperationError();
    _notify();
  }

  /// Restarts the dismissal of the current error from now.
  ///
  /// The view calls this whenever it creates the error element, for example
  /// when a collapsed tree is reopened, because the fade-out animation starts
  /// over with the new element.
  void restartOperationErrorDismissal() {
    if (_operationError == null) {
      return;
    }
    _startOperationErrorTimer();
  }

  void focusPath(String path) {
    if (!_allowPath(path)) {
      return;
    }
    _focusedPath = normalizeWorkspacePath(path);
    _notify();
  }

  bool _isWithinRoot(String path) => !path.contains('\\') && isWithinWorkspaceFolder(path, rootPath);

  bool _allowPath(String path) {
    if (_isWithinRoot(path)) {
      return true;
    }
    _setOperationError('The path "$path" is outside the project root.');
    return false;
  }

  Future<bool> _runMutation(Future<void> Function() operation) async {
    if (_busy) {
      return false;
    }
    _busy = true;
    _resetOperationError();
    tabs.clearMessages();
    _notify();
    try {
      await operation();
      return true;
    } catch (error) {
      _setOperationError(
        userFacingErrorMessage(
          error,
          fallback: 'Workspace operation failed.',
        ),
      );
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  /// Reloads the visible file-tree structure from the workspace.
  Future<void> refresh() async {
    final generation = ++_refreshGeneration;
    final root = workspace.root.getFolder(rootPath);
    final resources = await root.getChildren(recursive: true);
    final tree = _buildTree(root, resources);
    if (_disposed || generation != _refreshGeneration) {
      return;
    }
    _fullRoot = tree;
    if (tree.findFolder(_focusedPath) == null) {
      _focusedPath = rootPath;
    }
    _notify();
  }

  FileTreeFolderNode _buildTree(
    WorkspaceFolder root,
    List<WorkspaceResource> resources,
  ) {
    final folders = <String, WorkspaceFolder>{root.path: root};
    final children = <String, List<FileTreeNode>>{};

    for (final resource in resources) {
      if (resource is WorkspaceFolder) {
        folders[resource.path] = resource;
      } else if (resource is WorkspaceFile) {
        final isIgnored = !_isVisibleFileTreePath(resource.path);
        children
            .putIfAbsent(resource.parent.path, () => [])
            .add(
              FileTreeFileNode(
                resource,
                openable: isSupportedFile(resource.path),
                isIgnored: isIgnored,
              ),
            );
      }
    }

    final folderPaths = folders.keys.where((path) => path != root.path).toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final builtFolders = <String, FileTreeFolderNode>{};
    for (final folderPath in folderPaths) {
      final folder = folders[folderPath]!;
      final folderChildren = children[folderPath] ?? <FileTreeNode>[];
      folderChildren.addAll(
        builtFolders.values.where((node) => node.resource.parent.path == folderPath),
      );
      _sortNodes(folderChildren);
      builtFolders[folderPath] = FileTreeFolderNode(
        folder,
        children: folderChildren,
        isIgnored: !_isVisibleFileTreePath(folderPath),
      );
    }

    final rootChildren = children[root.path] ?? <FileTreeNode>[];
    rootChildren.addAll(
      builtFolders.values.where((node) => node.resource.parent.path == root.path),
    );
    _sortNodes(rootChildren);
    return FileTreeFolderNode(root, children: rootChildren, isIgnored: !_isVisibleFileTreePath(root.path));
  }

  void _sortNodes(List<FileTreeNode> nodes) {
    nodes.sort((left, right) {
      if (left is FileTreeFolderNode && right is FileTreeFileNode) {
        return -1;
      }
      if (left is FileTreeFileNode && right is FileTreeFolderNode) {
        return 1;
      }
      return left.resource.basename.compareTo(right.resource.basename);
    });
  }

  void _handleWorkspaceEvent(WorkspaceChangeEvent event) {
    if (event.type == WorkspaceChangeEventType.modify) {
      return;
    }
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 50), () {
      unawaited(refresh());
    });
  }

  void _handleTabsChanged() => _notify();

  void _setOperationError(String message) {
    _resetOperationError();
    _operationError = message;
    _operationErrorId++;
    _startOperationErrorTimer();
    _notify();
  }

  void _startOperationErrorTimer() {
    _operationErrorTimer?.cancel();
    _operationErrorTimer = Timer(operationErrorDismissDelay + operationErrorFadeDuration, clearOperationError);
  }

  /// Clears the error and cancels any pending dismissal, without notifying.
  void _resetOperationError() {
    _operationErrorTimer?.cancel();
    _operationErrorTimer = null;
    _operationError = null;
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _refreshDebounce?.cancel();
    _operationErrorTimer?.cancel();
    tabs.removeListener(_handleTabsChanged);
    unawaited(_workspaceSubscription?.cancel());
    _workspaceSubscription = null;
    super.dispose();
  }
}

Set<String> _pathsWithAncestors(Iterable<String> paths) {
  final result = <String>{};
  for (final path in paths) {
    var current = normalizeWorkspacePath(path);
    while (current.isNotEmpty) {
      result.add(current);
      current = parentWorkspacePath(current);
    }
  }
  return result;
}

/// Whether [path] should be presented as a regular file-tree entry.
///
/// Top-level dotfiles and dotfolders, including their descendants, are marked
/// as ignored. Nested dot entries remain visible.
bool _isVisibleFileTreePath(String path) {
  final normalized = normalizeWorkspacePath(path);
  if (normalized.isEmpty) {
    return false;
  }
  return !normalized.split('/').first.startsWith('.');
}
