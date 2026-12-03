// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:js_interop';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:jaspr/jaspr.dart';
import 'package:web/web.dart' as web;

import '../../shared/app_event_bus.dart';
import '../../shared/components/context_menu.dart';
import '../../shared/supported_file_types.dart';
import 'code_mirror_tab.dart';

/// Creates text tabs and synchronizes them with workspace and LSP changes.
final class CodeMirrorTabAdapter extends EditorTabAdapter<Component> {
  /// Creates an adapter for files using the codemirror editor.
  CodeMirrorTabAdapter({
    required this.projectRoot,
    this.contextMenu,
    this.analyzerEnabled = true,
    this.events,
    this.onRun,
    this.readSystemFile,
  });

  final String projectRoot;
  final ContextMenuController? contextMenu;
  final bool analyzerEnabled;
  final AppEventBus? events;
  final void Function()? onRun;

  /// Reads URI-addressed files that are outside the project workspace.
  final Future<String> Function(Uri uri)? readSystemFile;

  TabsController<Component>? _tabs;
  LanguageServerClient? _languageServerClient;
  StreamSubscription<bool>? _analysisSubscription;
  StreamSubscription<web.MouseEvent>? _tooltipSubscription;

  @override
  void register(TabsController<Component> tabs) {
    _tabs = tabs;

    _tooltipSubscription = web.EventStreamProviders.mouseDownEvent.forTarget(web.document).listen((event) {
      final target = event.target;
      if (target != null && target.isA<web.Element>()) {
        final element = target as web.Element;
        if (element.closest('.cm-tooltip') != null) {
          return;
        }
      }
      CodeMirrorEditor.hideAllTooltips();
    });
  }

  @override
  Future<EditorTab<Component>?> createWorkspaceTab(String path) async {
    final tabs = _tabs;
    if (tabs == null) {
      return null;
    }
    if (!isTextFile(path)) {
      return null;
    }
    final content = await tabs.workspaceResourceApi.root.getFile(path).readContent();
    return WorkspaceCodeMirrorTab(
      path: path,
      content: content,
      onSaveAll: _saveAll,
      onOpenMarkdownLink: _openMarkdownLink,
      onRun: onRun,
      workspaceResourceApi: tabs.workspaceResourceApi,
      languageServerClient: _languageServerClient,
      contextMenu: contextMenu,
      analyzerEnabled: analyzerEnabled,
      events: events,
    );
  }

  @override
  Future<EditorTab<Component>?> createSystemTab(Uri uri) async {
    final reader = readSystemFile;
    if (_tabs == null || reader == null || !isTextFile(uri.path)) {
      return null;
    }
    return SystemCodeMirrorTab(
      uri: uri,
      content: await reader(uri),
      onRun: onRun,
      languageServerClient: _languageServerClient,
    );
  }

  void _saveAll() {
    final tabs = _tabs;
    if (tabs != null) {
      unawaited(tabs.saveAllTabs().catchError((_) {}));
    }
  }

  // Returns whether the preview should prevent the browser's default navigation.
  bool _openMarkdownLink(String sourcePath, String href) {
    final uri = Uri.tryParse(href.trim());
    if (uri != null && uri.host.isNotEmpty && (uri.isScheme('http') || uri.isScheme('https'))) {
      web.window.open(uri.toString(), '_blank', 'noopener,noreferrer');
      return true;
    }
    if (uri == null || uri.hasScheme || uri.hasAuthority || uri.path.isEmpty) {
      return false;
    }

    final String path;
    try {
      final decodedPath = Uri.decodeComponent(uri.path);
      path = decodedPath.startsWith('/')
          ? joinWorkspacePath(projectRoot, decodedPath.substring(1))
          : joinWorkspacePath(parentWorkspacePath(sourcePath), decodedPath);
    } on FormatException {
      return true;
    }
    if (path.isNotEmpty && isWithinWorkspaceFolder(path, projectRoot)) {
      unawaited(_openWorkspaceLink(path));
    }
    return true;
  }

  Future<void> _openWorkspaceLink(String path) async {
    final tabs = _tabs;
    if (tabs == null) {
      return;
    }
    try {
      // Skip missing link targets without reporting a file-open error.
      if (await tabs.workspaceResourceApi.fileExist(path)) {
        await tabs.openWorkspaceFile(path);
      }
    } catch (_) {
      // TabsViewModel already reports failures from opening a file.
    }
  }

  void attachLanguageServerClient(LanguageServerClient? languageServerClient) {
    if (identical(_languageServerClient, languageServerClient)) {
      return;
    }
    _languageServerClient = languageServerClient;
    _analysisSubscription?.cancel();
    _analysisSubscription = languageServerClient?.codeMirrorLspClient.analysisStatus.listen((isAnalyzing) {
      if (isAnalyzing) {
        return;
      }
      final tab = _tabs?.activeTab;
      if (tab case CodeMirrorTab(:final container, :final editor) when container.isConnected) {
        editor.triggerLspRefresh();
      }
    });

    if (_tabs?.allTabs case final allTabs?) {
      for (final tab in allTabs) {
        if (tab is CodeMirrorTab) {
          tab.editor.attachLanguageServerClient(languageServerClient);
        }
      }
    }
  }

  @override
  void dispose() {
    unawaited(_analysisSubscription?.cancel());
    unawaited(_tooltipSubscription?.cancel());
    _analysisSubscription = null;
    _tooltipSubscription = null;
    _tabs = null;
  }
}
