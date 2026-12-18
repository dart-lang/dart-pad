// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:typed_data';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:logging/logging.dart';
import 'package:tar/tar.dart';
import 'package:yaml/yaml.dart';

import '../shared/browser_download.dart';
import '../shared/events/error_toast_event.dart';
import '../shared/events/log_event.dart';
import '../shared/gzip/gzip.dart';
import 'workspace_session.dart';

const _defaultArchiveBaseName = 'dartpad_project';
const _archiveExtension = '.tar.gz';
const _regularFileMode = 420; // 0644
const _excludedDirectoryNames = {'.dart_tool', '.git'};

/// Saves open tabs, packs [session]'s workspace into a `.tar.gz` archive, and
/// hands it to [download].
///
/// Failures are reported through [session]'s events. Nothing is downloaded or
/// reported once [isStillCurrent] returns false, e.g. after the workspace was
/// replaced while the export was running.
Future<void> exportSessionArchive(
  WorkspaceSession session, {
  required bool Function() isStillCurrent,
  DownloadBytes download = downloadBytes,
}) async {
  try {
    await session.tabs.saveAllTabs();
    if (!isStillCurrent()) {
      return;
    }
    final api = session.repository.workspaceResourceApi;
    final projectRoot = session.initialProject.root;
    final bytes = await exportWorkspaceArchive(api, projectRoot: projectRoot);
    final baseName = await resolveArchiveBaseName(api, projectRoot: projectRoot);
    if (isStillCurrent()) {
      download('$baseName$_archiveExtension', bytes);
    }
  } catch (error, stackTrace) {
    if (isStillCurrent()) {
      const message = 'Could not export project archive.';
      session.events
        ..dispatch(LogEvent(message, level: Level.SEVERE, error: error, stackTrace: stackTrace))
        ..dispatch(const ErrorToastEvent(message));
    }
  }
}

/// Whether a workspace-relative [path] should be included in exported archives.
///
/// Excludes `.dart_tool/` and `.git/` anywhere in the workspace, and `build/`
/// at the workspace or [projectRoot] level (nested source directories such as
/// `lib/build/` are preserved).
bool isExportableProjectPath(String path, {String projectRoot = ''}) {
  final normalized = normalizeWorkspacePath(path);
  if (normalized.isEmpty) {
    return false;
  }
  final segments = normalized.split('/');
  if (_excludedDirectoryNames.any(segments.contains)) {
    return false;
  }
  final root = normalizeWorkspacePath(projectRoot);
  final buildDirs = {'build', if (root.isNotEmpty) '$root/build'};
  return !buildDirs.any((dir) => normalized == dir || normalized.startsWith('$dir/'));
}

/// Packs all exportable workspace files from [api] into a deterministic `.tar.gz` archive.
Future<Uint8List> exportWorkspaceArchive(
  WorkspaceResourceApi api, {
  String projectRoot = '',
}) async {
  final resources = await api.listDirectory(path: '', recursive: true);
  final filePaths = <String>[
    for (final resource in resources)
      if (resource.type != 'folder' && isExportableProjectPath(resource.path, projectRoot: projectRoot))
        normalizeWorkspacePath(resource.path),
  ]..sort();

  // Reads files lazily as the tar writer consumes entries.
  Stream<TarEntry> entries() async* {
    for (final path in filePaths) {
      yield TarEntry.data(TarHeader(name: path, mode: _regularFileMode), await api.readFileAsBytes(path));
    }
  }

  final builder = await entries()
      .transform(tarWriter)
      .transform(gzipEncoder)
      .fold(BytesBuilder(copy: false), (builder, chunk) => builder..add(chunk));
  return builder.takeBytes();
}

/// Resolves the archive base name (without extension) from the package name in
/// `pubspec.yaml`, falling back to `dartpad_project`.
///
/// A `pubspec.yaml` under [projectRoot] takes precedence over the workspace root.
Future<String> resolveArchiveBaseName(
  WorkspaceResourceApi api, {
  String projectRoot = '',
}) async {
  final normalizedRoot = normalizeWorkspacePath(projectRoot);
  final candidates = [
    if (normalizedRoot.isNotEmpty) joinWorkspacePath(normalizedRoot, 'pubspec.yaml'),
    'pubspec.yaml',
  ];

  for (final path in candidates) {
    if (!await api.fileExist(path)) {
      continue;
    }
    try {
      final yaml = loadYaml(utf8.decode(await api.readFileAsBytes(path)));
      final name = yaml is Map<Object?, Object?> ? yaml['name'] : null;
      final sanitized = name is String ? _sanitizeFileName(name) : '';
      if (sanitized.isNotEmpty) {
        return sanitized;
      }
    } on FormatException {
      // Covers both invalid UTF-8 and malformed YAML (YamlException).
      continue;
    }
  }

  return _defaultArchiveBaseName;
}

String _sanitizeFileName(String raw) {
  final replaced = raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]+'), '_');
  return replaced.replaceAll(RegExp(r'^[._-]+|[._-]+$'), '');
}
