// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:web/web.dart' as web;

import 'view_models/tabs_view_model.dart';

enum _LinkKind { external, workspace, ignore }

/// Handles a link from the editor file at [sourcePath].
///
/// Always calls [preventDefault] so a link never navigates or reloads the
/// DartPad tab itself. Links that are neither external nor workspace paths are
/// ignored.
void openEditorLink(
  String sourcePath,
  String href, {
  required String projectRoot,
  required TabsViewModel tabs,
  required void Function() preventDefault,
}) {
  preventDefault();
  final uri = Uri.tryParse(href.trim());
  if (uri == null) {
    return;
  }

  switch (_classifyLink(uri)) {
    case .external:
      _openExternalLink(uri);
    case .workspace:
      unawaited(_openWorkspaceLink(uri, sourcePath: sourcePath, projectRoot: projectRoot, tabs: tabs));
    case .ignore:
      return;
  }
}

_LinkKind _classifyLink(Uri uri) {
  // mailto links open in a new tab so a web mail handler can't replace DartPad.
  if (isExternalHttpUri(uri) || uri.isScheme('mailto')) {
    return .external;
  }
  if (!uri.hasScheme && !uri.hasAuthority && uri.path.isNotEmpty) {
    return .workspace;
  }
  return .ignore;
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
  final path = resolveWorkspaceUriPath(
    uri,
    sourcePath: sourcePath,
    projectRoot: projectRoot,
  );
  if (path == null) {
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
