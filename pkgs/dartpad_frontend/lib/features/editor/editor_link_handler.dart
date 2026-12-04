// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:web/web.dart' as web;

import 'view_models/tabs_view_model.dart';

enum _LinkKind { external, workspace, passthrough }

/// Handles a link from the editor file at [sourcePath].
///
/// Calls [preventDefault] before handling an external or workspace link.
void openEditorLink(
  String sourcePath,
  String href, {
  required String projectRoot,
  required TabsViewModel tabs,
  required void Function() preventDefault,
}) {
  final uri = Uri.tryParse(href.trim());
  if (uri == null) {
    return;
  }

  switch (_classifyLink(uri)) {
    case .external:
      preventDefault();
      _openExternalLink(uri);
    case .workspace:
      preventDefault();
      unawaited(_openWorkspaceLink(uri, sourcePath: sourcePath, projectRoot: projectRoot, tabs: tabs));
    case .passthrough:
      return;
  }
}

_LinkKind _classifyLink(Uri uri) {
  if (uri.host.isNotEmpty && (uri.isScheme('http') || uri.isScheme('https'))) {
    return .external;
  }
  if (!uri.hasScheme && !uri.hasAuthority && uri.path.isNotEmpty) {
    return .workspace;
  }
  return .passthrough;
}

void _openExternalLink(Uri uri) {
  web.window.open(uri.toString(), '_blank', 'noopener,noreferrer');
}

Future<void> _openWorkspaceLink(
  Uri uri, {
  required String sourcePath,
  required String projectRoot,
  required TabsViewModel tabs,
}) async {
  final String path;
  try {
    final decodedPath = Uri.decodeComponent(uri.path);
    path = decodedPath.startsWith('/')
        ? joinWorkspacePath(projectRoot, decodedPath.substring(1))
        : joinWorkspacePath(parentWorkspacePath(sourcePath), decodedPath);
  } on FormatException {
    return;
  }
  if (path.isEmpty || !isWithinWorkspaceFolder(path, projectRoot)) {
    return;
  }

  try {
    // Skip missing link targets without reporting a file-open error.
    if (await tabs.workspaceResourceApi.fileExist(path)) {
      await tabs.openWorkspaceFile(path);
    }
  } catch (_) {
    // Existence checks fail silently. TabsViewModel reports file-open failures.
  }
}
