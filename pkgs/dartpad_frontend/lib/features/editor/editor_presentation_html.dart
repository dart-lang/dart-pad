// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:js_interop';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:web/web.dart' as web;

import '../shared/supported_file_types.dart';

final _whitespace = RegExp(r'\s+');

/// Reads a supported workspace image file at [path] as a MIME-correct base64
/// `data:` URL, or returns `null` when unsupported, missing, empty, or unreadable.
Future<String?> readWorkspaceImageDataUrl(WorkspaceResourceApi api, String path) async {
  final mimeType = imageMimeTypeForPath(path);
  if (mimeType == null) {
    return null;
  }
  try {
    final bytes = await api.readFileAsBytes(path);
    return bytes.isEmpty ? null : 'data:$mimeType;base64,${base64Encode(bytes)}';
  } catch (_) {
    return null;
  }
}

/// Renders [sanitizedHtml] into [container] and resolves project images from
/// [workspaceResourceApi] asynchronously.
///
/// Non-external `img[src]` and `source[srcset]` attributes are stripped inside
/// an inert `<template>` before attaching the DOM so the browser never fetches
/// relative URLs from the host origin.
Future<void> renderPresentationHtml(
  web.HTMLElement container,
  String sanitizedHtml, {
  required String sourcePath,
  required String projectRoot,
  required WorkspaceResourceApi workspaceResourceApi,
  required bool Function() isCancelled,
}) async {
  // 1. Parse into an inert <template> so the browser does not start fetching
  // relative URLs against the host origin before we rewrite/strip them.
  final template = web.HTMLTemplateElement()..innerHTML = sanitizedHtml.toJS;
  final fragment = template.content;
  final pending = <Future<void> Function()>[];

  for (final element in _queryElements(fragment, 'img')) {
    element
      ..setAttribute('referrerpolicy', 'no-referrer')
      ..setAttribute('loading', 'lazy');
    final rawSrc = element.getAttribute('src');
    if (rawSrc == null || _isExternalImageUrl(rawSrc)) {
      continue;
    }
    element.removeAttribute('src');
    final path = _resolveWorkspaceImagePath(rawSrc, sourcePath: sourcePath, projectRoot: projectRoot);
    if (path == null) {
      continue;
    }
    // Defer the workspace read until after the fragment is mounted so text and
    // external images render immediately without blocking on local I/O.
    pending.add(() async {
      final dataUrl = await readWorkspaceImageDataUrl(workspaceResourceApi, path);
      if (!isCancelled() && dataUrl != null) {
        element.setAttribute('src', dataUrl);
      }
    });
  }

  // Drop <source srcset> containing any non-external candidate so <picture>
  // falls back to its workspace-resolved <img> instead of hitting the host origin.
  for (final element in _queryElements(fragment, 'source[srcset]')) {
    if (!_isExternalSrcset(element.getAttribute('srcset')!)) {
      element.removeAttribute('srcset');
    }
  }

  // 2. Mount the sanitized, stripped DOM synchronously before any await.
  container
    ..textContent = ''
    ..appendChild(fragment);

  // 3. Hydrate local workspace images in-place on the attached <img> elements.
  if (pending.isNotEmpty && !isCancelled()) {
    await Future.wait([for (final task in pending) task()]);
  }
}

Iterable<web.Element> _queryElements(web.DocumentFragment fragment, String selector) sync* {
  final nodes = fragment.querySelectorAll(selector);
  for (var i = 0; i < nodes.length; i++) {
    yield nodes.item(i)! as web.Element;
  }
}

bool _isExternalSrcset(String srcset) {
  final candidates = [
    for (final part in srcset.split(','))
      if (part.trim().isNotEmpty) part.trim().split(_whitespace),
  ];
  return candidates.isNotEmpty && candidates.every((parts) => parts.length <= 2 && _isExternalImageUrl(parts.first));
}

// Treats http(s) and protocol-relative (//host/...) URLs as external; anything
// without a host (relative, root-relative, data:, etc.) is handled locally.
bool _isExternalImageUrl(String rawUrl) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null || uri.host.isEmpty) {
    return false;
  }
  return isExternalHttpUri(uri) || (!uri.hasScheme && uri.hasAuthority);
}

String? _resolveWorkspaceImagePath(String rawUrl, {required String sourcePath, required String projectRoot}) {
  final uri = Uri.tryParse(rawUrl.trim());
  if (uri == null) {
    return null;
  }
  final path = resolveWorkspaceUriPath(uri, sourcePath: sourcePath, projectRoot: projectRoot);
  return path != null && imageMimeTypeForPath(path) != null ? path : null;
}
