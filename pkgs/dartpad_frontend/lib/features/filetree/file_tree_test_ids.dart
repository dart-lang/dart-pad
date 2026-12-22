// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// The attributes of an element that only needs a test [id].
Map<String, String> testIdAttribute(String id) => {'data-testid': id};

/// `data-testid` values rendered by the file tree.
///
/// Tests select elements through these instead of styling classes, so restyling
/// the tree does not break them. Controls with a unique role and accessible
/// name, such as the "New file or folder" button or the tree itself, are
/// selected by those and need no test id.
abstract final class FileTreeTestIds {
  /// The expanded file tree.
  static const root = 'file-tree';

  /// The narrow rail shown while the file tree is collapsed.
  static const rail = 'file-tree-rail';

  static const header = 'file-tree-header';
  static const title = 'file-tree-title';

  /// The hidden `<input type="file">` behind "Add from Device…".
  static const deviceFileInput = 'file-tree-device-file-input';

  /// The row of the file at workspace [path].
  static String fileRow(String path) => 'file-tree-file-row:$path';

  /// The row of the folder at workspace [path], without its children.
  static String folderRow(String path) => 'file-tree-folder-row:$path';

  /// The container holding a folder's row and its [folderChildren].
  static const folder = 'file-tree-folder';
  static const folderChildren = 'file-tree-folder-children';

  static const folderIcon = 'file-tree-folder-icon';
  static const dartFileIcon = 'file-tree-dart-file-icon';
  static const yamlFileIcon = 'file-tree-yaml-file-icon';

  /// The icon of a file without a more specific icon.
  static const fileIcon = 'file-tree-file-icon';

  /// The visible text input used to name a new or renamed entry.
  static const nameInput = 'file-tree-name-input';

  /// A hidden name input rendered ahead of time so it can be focused within
  /// the click that starts creation.
  static const preparedNameInput = 'file-tree-prepared-name-input';

  /// The validation message below an invalid [nameInput].
  static const validationMessage = 'file-tree-validation-message';
}
