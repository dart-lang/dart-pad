// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// @docImport 'file_tree_view.dart';
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dartpad_editor/dartpad_editor.dart';

/// A file-system resource displayed in the workspace tree.
sealed class FileTreeNode {
  /// Creates a tree node for [resource].
  const FileTreeNode(this.resource, {this.isIgnored = false});

  /// The workspace resource represented by this node.
  final WorkspaceResource resource;

  /// Whether this node represents an ignored/hidden resource.
  final bool isIgnored;
}

/// A file displayed in the workspace tree.
final class FileTreeFileNode extends FileTreeNode {
  /// Creates a file node for [resource].
  const FileTreeFileNode(
    WorkspaceFile super.resource, {
    required this.openable,
    super.isIgnored = false,
  });

  /// Whether the file can be opened in an editor or preview tab.
  final bool openable;
}

/// A folder and its immediate [children] in the workspace tree.
final class FileTreeFolderNode extends FileTreeNode {
  /// Creates a folder node for [resource] containing [children].
  FileTreeFolderNode(
    WorkspaceFolder super.resource, {
    Iterable<FileTreeNode> children = const [],
    super.isIgnored,
  }) : children = List.unmodifiable(children);

  /// The immutable list of immediate child nodes.
  final List<FileTreeNode> children;

  /// Recursively checks if a node exists in this subtree with the given [path].
  bool exists(String path) {
    if (resource.path == path) {
      return true;
    }
    for (final child in children) {
      if (child is FileTreeFolderNode) {
        if (child.exists(path)) {
          return true;
        }
      } else if (child.resource.path == path) {
        return true;
      }
    }
    return false;
  }

  /// Recursively checks if a folder exists in this subtree with the given [path].
  bool isFolder(String path) {
    if (resource.path == path) {
      return true;
    }
    for (final child in children) {
      if (child is FileTreeFolderNode) {
        if (child.isFolder(path)) {
          return true;
        }
      }
    }
    return false;
  }

  /// Recursively finds a folder in this subtree with the given [path].
  FileTreeFolderNode? findFolder(String path) {
    if (resource.path == path) {
      return this;
    }
    for (final child in children) {
      if (child is FileTreeFolderNode) {
        final found = child.findFolder(path);
        if (found != null) {
          return found;
        }
      }
    }
    return null;
  }
}

/// The kind of workspace entry being created.
enum FileTreeEntryKind {
  /// A workspace file.
  file,

  /// A workspace folder.
  folder,
}

/// How long an operation error stays fully visible before it starts fading out.
const operationErrorDismissDelay = Duration(seconds: 5);

/// How long an operation error takes to fade out before it is removed.
const operationErrorFadeDuration = Duration(milliseconds: 300);

/// An immutable snapshot of all state rendered by [FileTreeView].
final class FileTreeState {
  /// Creates a file-tree state snapshot.
  const FileTreeState({
    required this.root,
    required this.activeFile,
    required this.operationError,
    required this.busy,
    required this.dirtyEntries,
    required this.focusedPath,
    this.rootPath = '',
    this.operationErrorId = 0,
  });

  /// The root node whose children are displayed in the tree.
  final FileTreeFolderNode root;

  /// The path displayed in the active editor tab.
  final String activeFile;

  /// The latest user-facing workspace operation error.
  final String? operationError;

  /// Identifies the occurrence of [operationError], so a repeated message restarts its fade-out.
  final int operationErrorId;

  /// Whether a workspace mutation is in progress.
  final bool busy;

  /// File and ancestor folder paths containing unsaved changes.
  final Set<String> dirtyEntries;

  /// The path of the folder currently focused in the file tree.
  final String focusedPath;

  /// The fixed project boundary; focus may only move within this folder.
  final String rootPath;

  /// Checks if creating or renaming an entry with [newName] at [currentPath] conflicts
  /// with any existing resource in the root folder.
  ///
  /// Returns an error message if there is a conflict, or `null` otherwise.
  String? checkFileTreeConflict({
    required String currentPath,
    required String newName,
  }) {
    final newPath = joinWorkspacePath(parentWorkspacePath(currentPath), newName);
    if (newPath != currentPath && root.exists(newPath)) {
      return 'A file or folder already exists at "$newPath".';
    }
    return null;
  }
}

/// The outcome of creating or adding a file from the file tree.
enum FileActionResult {
  /// Nothing was saved.
  failed,

  /// The file is in the workspace and the tree, but no editor tab opened.
  added,

  /// The file was added and an editor tab opened.
  opened,
}

/// User actions exposed by the file-tree view model.
final class FileTreeActions {
  /// Creates the action bundle consumed by [FileTreeView].
  const FileTreeActions({
    required this.createFile,
    required this.addFile,
    required this.createFolder,
    required this.renameFile,
    required this.renameFolder,
    required this.deleteFile,
    required this.deleteFolder,
    required this.moveEntry,
    required this.openWorkspaceFile,
    required this.clearOperationError,
    required this.restartOperationErrorDismissal,
    required this.focusPath,
  });

  /// Creates a file and opens it if it can be shown in a tab.
  final Future<FileActionResult> Function(String parentPath, String name) createFile;

  /// Adds a file picked from the user's device and opens it if it can be shown
  /// in a tab.
  ///
  /// The `readBytes` callback is only called once the file passes validation.
  final Future<FileActionResult> Function(
    String parentPath,
    String name,
    int size,
    Future<Uint8List> Function() readBytes,
  )
  addFile;

  /// Creates a folder in the selected folder.
  final Future<void> Function(String parentPath, String name) createFolder;

  /// Renames the file at the supplied path.
  final Future<void> Function(String path, String newName) renameFile;

  /// Renames the folder at the supplied path.
  final Future<void> Function(String path, String newName) renameFolder;

  /// Deletes the file at the supplied path.
  final Future<void> Function(String path) deleteFile;

  /// Deletes the folder at the supplied path and all of its contents.
  final Future<void> Function(String path) deleteFolder;

  /// Moves the entry into the target folder.
  final Future<void> Function(String sourcePath, String targetFolderPath) moveEntry;

  /// Opens the file at the supplied path.
  final FutureOr<void> Function(String path) openWorkspaceFile;

  /// Clears the current operation error.
  final void Function() clearOperationError;

  /// Restarts the pending dismissal of the current operation error, so it
  /// matches a fade-out animation that has started over.
  final void Function() restartOperationErrorDismissal;

  /// Focuses the file tree on the folder at the supplied path.
  final void Function(String path) focusPath;
}
