// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dartpad/dartpad.dart';
import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import 'app_styles.dart';
import 'features/bottom_panel/views/bottom_panel.dart';
import 'features/editor/codemirror/code_mirror_tab.dart';
import 'features/editor/components/editor_shell.dart';
import 'features/editor/components/error_toast.dart';
import 'features/editor/components/main_editor_actions.dart';
import 'features/editor/components/pubspec_editor_actions.dart';
import 'features/editor/components/small_screen_tab_bar.dart';
import 'features/editor/models/tab_descriptor.dart';
import 'features/filetree/file_tree_view.dart';
import 'features/persistence/persisted_project_state.dart';
import 'features/persistence/persistence_notice_banner.dart';
import 'features/persistence/project_persistence_controller.dart';
import 'features/persistence/project_persistence_state.dart';
import 'features/persistence/project_store.dart';
import 'features/preview/models/device_mode.dart';
import 'features/preview/models/preview_state.dart';
import 'features/preview/models/run_mode.dart';
import 'features/preview/view/preview_container.dart';
import 'features/shared/analyzer_configuration.dart';
import 'features/shared/app_event_bus.dart';
import 'features/shared/browser_device.dart';
import 'features/shared/browser_download.dart';
import 'features/shared/components/app_bar.dart';
import 'features/shared/components/command_palette.dart';
import 'features/shared/components/context_menu.dart';
import 'features/shared/components/error_dialog.dart';
import 'features/shared/components/footer.dart';
import 'features/shared/components/panel_visibility.dart';
import 'features/shared/components/shortcut_definitions.dart';
import 'features/shared/components/shortcuts_dialog.dart';
import 'features/shared/events/error_toast_event.dart';
import 'features/shared/events/log_event.dart';
import 'features/shared/events/open_console_event.dart';
import 'features/shared/panel_layout_controller.dart';
import 'features/shared/project_exceptions.dart';
import 'features/shared/sdk_info.dart';
import 'features/shared/task_status.dart';
import 'features/shared/workspace_mode.dart';
import 'features/startup/analyzer_policy.dart';
import 'features/startup/examples.g.dart';
import 'features/startup/initial_project_state.dart';
import 'features/startup/project_loader.dart';
import 'features/startup/project_request.dart';
import 'features/startup/project_source.dart';
import 'features/startup/query_parameters.dart';
import 'features/startup/remembered_sample.dart';
import 'features/workspace/data/workspace_repository.dart';
import 'features/workspace/embed_message_controller.dart';
import 'features/workspace/embed_runtime_controller.dart';
import 'features/workspace/project_archive.dart';
import 'features/workspace/workspace_layout.dart';
import 'features/workspace/workspace_lifecycle.dart';
import 'features/workspace/workspace_session.dart';
import 'sdks.g.dart';

/// Smallest screen width when the screen is considered to be a large screen.
const minLargeScreenWidth = 866.0;

Future<Project> _loadProjectSource(ProjectSource source) => source.loadProject();

/// The deliberately small first production slice of DartPad.
final class App extends StatefulComponent {
  const App({
    this.initialUri,
    this.projectStore,
    this.downloadFile = downloadBytes,
    this.loadSource = _loadProjectSource,
    this.createRepository = WorkspaceRepository.create,
    super.key,
  });

  final Uri? initialUri;
  final ProjectStore? projectStore;

  /// Delivers exported files to the user; replaceable so tests can capture downloads.
  final DownloadBytes downloadFile;
  final Future<Project> Function(ProjectSource source) loadSource;
  final WorkspaceRepository Function({
    required AppEventBus events,
    required SdkInfo sdk,
    required TaskStatusController taskStatus,
    WorkspaceResourceApi? localApi,
    bool deferWorker,
  })
  createRepository;

  @override
  State<App> createState() => _AppState();

  @css
  static List<StyleRule> get styles => _AppState.styles;
}

/// Composition root – wires all services and drives the startup lifecycle.
final class _AppState extends State<App> {
  late final bool _isEmbedMode;
  late final bool _enableAnalyzer;
  late final PanelLayoutController _panels;
  EmbedRuntimeController? _embedRuntime;
  late final EmbedMessageController _embedMessages;

  late final ProjectPersistenceController _persistence;

  /// Session whose archive export is running; scoped per session so a stale
  /// export cannot block exporting a replacement project.
  WorkspaceSession? _exportingSession;

  bool _isLargeScreen = true;

  /// Owns the workspace currently rendered and its worker resources.
  WorkspaceSession? _activeSession;

  /// Access for UI callbacks that require an existing workspace session.
  WorkspaceSession get _session => _activeSession!;

  /// Tracks source loading and file import before a worker session is ready.
  final TaskStatusController _loadingTasks = TaskStatusController();

  /// Incremented for each project load and on disposal. Async work compares its
  /// captured generation with this value to ignore superseded results.
  int _loadGeneration = 0;

  /// Load generation that installed [_activeSession], used to reject callbacks
  /// from that session once a newer project load has started.
  int _sessionLoadGeneration = 0;

  /// Blocks project resets and SDK switches during workspace preparation.
  /// Cleared when the worker is ready. File editing can start before that.
  bool _isInitializingWorkspace = true;

  /// Project root relative to the workspace; an empty string means its root.
  String get _projectDir => _activeSession?.initialProject.root ?? '';

  /// Failure shown when source loading, workspace preparation or SDK switching fails.
  _WorkspaceFailure? _workspacePreparationFailure;

  /// Original request to retry without restoring after saved-project import
  /// fails. Also selects the restore failure message and Start fresh action.
  Uri? _failedRestoreUri;
  bool _isCommandPaletteOpen = false;
  bool _isShortcutsOpen = false;

  SmallScreenTab _selectedSmallScreenTab = .code;
  StreamSubscription<web.Event>? _resizeSubscription;
  StreamSubscription<web.KeyboardEvent>? _keySubscription;

  SdkInfo get _currentSdk => _activeSession?.repository.sdk ?? defaultSdk;

  @override
  void initState() {
    super.initState();
    _enableAnalyzer = analyzerEnabledByDefault();
    _isEmbedMode = QueryParameters.isEmbeddedUri(component.initialUri ?? Uri.base);
    _isLargeScreen = web.window.innerWidth >= minLargeScreenWidth;
    _panels = PanelLayoutController(
      mode: _isEmbedMode ? WorkspaceMode.embed : WorkspaceMode.standalone,
      isSmallScreen: !_isLargeScreen,
    );
    _embedMessages = EmbedMessageController(onSourceCode: _injectSourceCode);
    if (_isEmbedMode) {
      _embedRuntime = EmbedRuntimeController(
        onPause: () {
          final session = _activeSession;
          if (session != null) {
            setState(() => _workspacePreparationFailure = null);
            unawaited(session.suspendRuntime(paused: true));
          }
        },
      );
    }
    _persistence = ProjectPersistenceController(
      enabled: !_isEmbedMode,
      store: component.projectStore,
    )..addListener(_onPersistenceChanged);
    _resizeSubscription = web.EventStreamProviders.resizeEvent.forTarget(web.window).listen((_) {
      _updateScreenSize();
    });
    _keySubscription = web.EventStreamProviders.keyDownEvent.forTarget(web.document).listen(_handleGlobalKeyDown);

    unawaited(_loadProject(component.initialUri ?? Uri.base));
  }

  /// Opens either the URL's source or a saved project, including subsequent
  /// project switches. Only the latest load may replace the visible session.
  Future<void> _loadProject(Uri uri, {bool startFresh = false, String? preferredSdkChannel}) async {
    final generation = ++_loadGeneration;
    setState(() {
      _isInitializingWorkspace = true;
      _workspacePreparationFailure = null;
      _failedRestoreUri = null;
    });
    PersistenceLoadStrategy? loadStrategy;
    try {
      await _loadingTasks.runTask(TaskKind.loadingCode, () async {
        final request = ProjectRequest.fromUri(uri, rememberedSampleId: _isEmbedMode ? null : readRememberedSample());
        final previous = _activeSession;
        try {
          await previous?.tabs.saveAllTabs();
        } catch (_) {
          if (_isCurrentLoad(generation)) {
            setState(() => _isInitializingWorkspace = false);
            previous?.events.dispatch(const ErrorToastEvent('Could not save files before switching projects.'));
          }
          return;
        }
        if (!_isCurrentLoad(generation)) {
          return;
        }
        // Set the initial presentation before loading:
        // the user may resize or open panels while waiting for it.
        _panels.applyInitialDefaults(
          previewRatio: request.initialSplitRatio,
          showEditorNavigation: !_isEmbedMode || request.files.toSet().length > 1,
          hints: request.panels,
        );
        final strategy = await _persistence.prepareLoad(request, startFresh: startFresh);
        loadStrategy = strategy;
        if (!_isCurrentLoad(generation)) {
          return;
        }
        if (strategy.mintedSessionId case final id?) {
          _writeSessionIdToUrl(request, id);
        }
        final project = switch (strategy.restoreProjectId) {
          final id? => await _loadSavedProject(id, request),
          null => await _loadProjectFromSource(request, preferredSdkChannel: preferredSdkChannel),
        };
        if (!_isCurrentLoad(generation)) {
          return;
        }
        await _openProject(project, generation: generation);
      }, blocksPreview: true);
    } catch (error) {
      if (_isCurrentLoad(generation)) {
        _showProjectLoadFailure(error, uri: uri, restoring: loadStrategy?.restoreProjectId != null);
      }
    }
  }

  bool _isCurrentLoad(int generation) => mounted && generation == _loadGeneration;

  Future<_LoadedProject> _loadProjectFromSource(ProjectRequest request, {String? preferredSdkChannel}) async {
    final contents = await component.loadSource(request.source);
    final initialState = InitialProjectState.resolve(
      request,
      contents,
      availableSdks,
      preferredChannel: preferredSdkChannel,
    );
    if (request.source case SampleProjectSource(:final sampleId?) when !_isEmbedMode) {
      rememberSample(sampleId);
    }
    return _LoadedProject(
      request: request,
      initialState: initialState,
      contents: contents,
    );
  }

  Future<_LoadedProject> _loadSavedProject(String id, ProjectRequest request) async {
    final saved = await _persistence.read(id);
    return _LoadedProject(
      request: request,
      initialState: saved.state.initialProject(availableSdks),
      contents: saved.state.project,
      saved: saved,
    );
  }

  /// Imports files before creating worker resources. Until a session takes
  /// ownership, this method also cleans up cancelled or failed imports.
  Future<void> _openProject(_LoadedProject project, {required int generation}) async {
    final localApi = MemoryWorkspaceResourceApi();
    WorkspaceSession? session;
    try {
      final snapshot = project.saved?.state;
      await _writeProject(localApi, contents: project.contents, snapshot: snapshot);
      if (!_isCurrentLoad(generation)) {
        return;
      }
      session = _replaceWorkspaceSession(project.initialState, localApi: localApi, generation: generation);
      for (final warning in project.contents.importWarnings) {
        session.events.dispatch(LogEvent(warning, level: Level.WARNING));
      }
      unawaited(
        _initializeWorkspace(
          session,
          tabs: snapshot?.restoredTabs(project.request.files),
          activeFile: snapshot?.activeFile,
          restoring: snapshot != null,
          projectId: project.saved?.id,
        ),
      );
    } finally {
      if (session == null) {
        await localApi.dispose();
      }
    }
  }

  /// Installs a session with a fresh worker so worker-local changes do not persist.
  /// Retires the old session after its editor subtree has unmounted.
  WorkspaceSession _replaceWorkspaceSession(
    InitialProjectState project, {
    required MemoryWorkspaceResourceApi localApi,
    required int generation,
  }) {
    final oldSession = _activeSession;
    final events = AppEventBus();
    final taskStatus = TaskStatusController();
    final repository = component.createRepository(
      events: events,
      sdk: project.sdk,
      taskStatus: taskStatus,
      localApi: localApi,
      deferWorker: _isEmbedMode,
    );
    late final WorkspaceSession session;
    session = WorkspaceSession.create(
      repository,
      initialProject: project,
      initialMode: project.mode,
      analyzerEnabled: _enableAnalyzer,
      onBeforeRun: _isEmbedMode ? () => _prepareEmbeddedRuntime(session) : null,
    );
    _embedRuntime?.observePreview(session.preview.containerElement);
    oldSession?.preview.removeListener(_onPreviewStateChanged);
    session.preview.addListener(_onPreviewStateChanged);
    setState(() {
      _activeSession = session;
      _sessionLoadGeneration = generation;
    });
    if (oldSession != null) {
      disposeAfterWorkspaceUnmount(context, oldSession.dispose);
    }
    return session;
  }

  void _showProjectLoadFailure(Object error, {required Uri uri, required bool restoring}) {
    final oldSession = _activeSession;
    oldSession?.preview.removeListener(_onPreviewStateChanged);
    setState(() {
      _activeSession = null;
      _isCommandPaletteOpen = false;
      _isInitializingWorkspace = false;
      _workspacePreparationFailure = _WorkspaceFailure(_describeProjectLoadFailure(error));
      _failedRestoreUri = restoring ? uri : null;
    });
    if (oldSession != null) {
      disposeAfterWorkspaceUnmount(context, oldSession.dispose);
    }
  }

  String _describeProjectLoadFailure(Object error) => switch (error) {
    QueryParameterValidationException() => 'You provided invalid configuration parameters in the URL: ${error.message}',
    ProjectPathException() => 'Invalid project path: ${error.message}',
    ProjectContentException() => 'Invalid project file: ${error.message}',
    PubPackageMetadataException() => 'Could not load package metadata: ${error.message}',
    PackageVersionNotFoundException() => 'Package version not found: ${error.message}.',
    ProjectSourceRetrievalException() => "The project couldn't be retrieved: ${error.message}",
    ProjectSourceException() => "Something is wrong with the project's source: ${error.message}",
    WorkspaceStartupException() => 'Something went wrong during startup: ${error.message}',
    _ => error.toString(),
  };

  Future<void> _writeProject(
    MemoryWorkspaceResourceApi api, {
    required Project contents,
    PersistedProjectState? snapshot,
  }) async {
    await ProjectLoader.writeFiles(api.root, contents);
    if (snapshot != null) {
      for (final folder in snapshot.folders) {
        await api.createFolder(folder);
      }
    }
  }

  void _onPersistenceChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  void _updateScreenSize() {
    final isLarge = web.window.innerWidth >= minLargeScreenWidth;
    if (_isLargeScreen != isLarge) {
      setState(() {
        _isLargeScreen = isLarge;
        _panels.updateScreenSize(isSmallScreen: !isLarge);
      });
    }
  }

  void _onPreviewStateChanged() {
    final state = _session.preview.state;
    if (state is PreviewStarting && !state.autoStart ||
        state is PreviewRestarting && !state.autoStart ||
        state is PreviewHotReloading) {
      _panels.expandPreview();
      if (!_isLargeScreen && _selectedSmallScreenTab != .output) {
        _panels.closeSmallScreenFileTree();
        setState(() {
          _selectedSmallScreenTab = .output;
        });
      }
    }
  }

  bool _isCurrent(WorkspaceSession session) =>
      mounted && _sessionLoadGeneration == _loadGeneration && identical(_activeSession, session);

  bool _isCurrentRuntime(WorkspaceSession session, int generation) =>
      _isCurrent(session) && session.runtimeGeneration == generation;

  Future<void> _injectSourceCode(String sourceCode) async {
    final session = _activeSession;
    final entrypoint = session?.preview.entrypoint;
    if (session == null || entrypoint == null || !_isCurrent(session)) {
      return;
    }
    try {
      await session.tabs.openWorkspaceFile(entrypoint);
      if (!_isCurrent(session)) {
        return;
      }
      final tab = session.tabs.getTab(entrypoint) as WorkspaceCodeMirrorTab;
      tab.editor.text = sourceCode;
      await session.tabs.saveAllTabs();
      if (_isCurrent(session)) {
        session.preview.useInjectedSource(sourceCode);
      }
    } catch (error, stackTrace) {
      if (!_isCurrent(session)) {
        return;
      }
      session.events.dispatch(
        LogEvent('Could not inject source code.', level: Level.SEVERE, error: error, stackTrace: stackTrace),
      );
      session.events.dispatch(const ErrorToastEvent('Could not load source code from the embedding page.'));
    }
  }

  /// Prepares an embed's worker and language server before running its code.
  ///
  /// Registered as onBeforeRun only in embed mode. Called on Run, Resume or
  /// Restart; loading an embedded example never calls it. Standalone DartPad
  /// and hot reload skip this hook.
  ///
  /// Announces activation through localStorage, allowing older embeds to pause
  /// without waiting for their cleanup. Reuses an existing runtime; otherwise
  /// saves retained editor buffers, starts a worker, runs pub get if needed and
  /// attaches LSP. The caller then compiles and starts the preview. Generation
  /// checks stop preparation if this runtime is paused or its session replaced.
  Future<void> _prepareEmbeddedRuntime(WorkspaceSession session) async {
    final generation = session.runtimeGeneration;
    _embedRuntime!.activate();
    if (!_isCurrentRuntime(session, generation)) {
      return;
    }
    if (session.repository.hasRuntime) {
      return;
    }
    setState(() => _workspacePreparationFailure = null);
    try {
      // Save without LSP before starting so the fresh worker sees dirty buffers.
      await session.tabs.saveAllTabs();
      if (!_isCurrentRuntime(session, generation)) {
        return;
      }
      final workspace = await session.repository.startWorker();
      if (!_isCurrentRuntime(session, generation)) {
        return;
      }
      final ready = await _initializeWorkspaceTools(
        session,
        workspace,
        session.initialProject,
        autoRun: false,
        runtimeGeneration: generation,
      );
      if (!ready && _isCurrentRuntime(session, generation)) {
        throw const WorkspaceStartupException('Could not prepare the example. Try Run again.');
      }
    } catch (error) {
      if (_isCurrentRuntime(session, generation)) {
        _embedRuntime!.release();
        unawaited(session.suspendRuntime());
        // Keep the log of a pub get that failed during this preparation, if any.
        setState(
          () => _workspacePreparationFailure = _WorkspaceFailure(
            _describeProjectLoadFailure(error),
            log: _workspacePreparationFailure?.log,
          ),
        );
      }
      rethrow;
    }
  }

  /// Opens initial tabs. Embeds wait for activation before creating a worker;
  /// standalone sessions start persistence and initialize tools immediately.
  Future<void> _initializeWorkspace(
    WorkspaceSession session, {
    List<TabDescriptor>? tabs,
    String? activeFile,
    bool restoring = false,
    String? projectId,
  }) async {
    try {
      await session.openProjectFiles(restoredTabs: tabs, activeFile: activeFile, continueOnTabOpenError: restoring);
      if (!_isCurrent(session)) {
        return;
      }
      _embedMessages.ready();
      if (_isEmbedMode) {
        setState(() => _isInitializingWorkspace = false);
        if (session.initialProject.request.autoRun && !isMobileBrowser()) {
          unawaited(session.preview.runCurrent(autoStart: true));
        }
        return;
      }
      _persistence.attach(session, projectId: projectId);
      await _persistence.flush();
      if (!_isCurrent(session)) {
        return;
      }
      final workspace = await session.repository.readyWorkspace;
      if (!_isCurrent(session)) {
        return;
      }
      setState(() => _isInitializingWorkspace = false);
      unawaited(_initializeWorkspaceTools(session, workspace, session.initialProject));
    } catch (error, stackTrace) {
      if (!_isCurrent(session)) {
        return;
      }
      final log = LogEvent('Workspace preparation failed.', level: Level.SEVERE, error: error, stackTrace: stackTrace);
      session.events.dispatch(log);
      setState(() {
        _isInitializingWorkspace = false;
        _workspacePreparationFailure = _WorkspaceFailure('The workspace could not be initialized: $error', log: log);
      });
    }
  }

  Future<bool> _initializeWorkspaceTools(
    WorkspaceSession session,
    Workspace workspace,
    InitialProjectState project, {
    bool autoRun = true,
    int? runtimeGeneration,
  }) async {
    final generation = runtimeGeneration ?? session.runtimeGeneration;
    var preparationSucceeded = true;
    if (project.hasPubspec) {
      final packageRoot = project.root;
      if (!_isCurrentRuntime(session, generation)) {
        return false;
      }
      try {
        await session.repository.pubGetOfflineFirst(
          path: packageRoot,
          projectRoot: packageRoot,
        );
      } catch (error, stackTrace) {
        preparationSucceeded = false;
        if (_isCurrentRuntime(session, generation)) {
          final log = LogEvent(
            'Pub get failed.',
            level: Level.SEVERE,
            error: error,
            stackTrace: stackTrace,
          );
          session.events.dispatch(log);
          setState(() {
            _workspacePreparationFailure = _WorkspaceFailure('Pub get failed while preparing the workspace.', log: log);
          });
          _openConsole(session, reveal: log);
        }
      }
    }

    if (!_isCurrentRuntime(session, generation)) {
      return false;
    }

    if (autoRun && preparationSucceeded && session.preview.entrypoint != null) {
      await session.preview.runCurrent(autoStart: true);
      if (!_isCurrentRuntime(session, generation)) {
        return false;
      }
    }
    if (_enableAnalyzer) {
      await _initializeAnalyzer(session, workspace, project.root, generation);
    }
    return preparationSucceeded;
  }

  /// Starts the analyzer with an editor root derived from [packageRoot].
  ///
  /// [packageRoot] is relative to the complete virtual [workspace]. It is
  /// `null` when no Dart package was detected and empty when the package is
  /// rooted at the workspace itself. The resulting editor root URI determines
  /// where analysis starts.
  Future<void> _initializeAnalyzer(
    WorkspaceSession session,
    Workspace workspace,
    String? packageRoot,
    int generation,
  ) async {
    try {
      session.analyzerStatus.beginInitialization();
      final languageServer = await workspace.startLanguageServer();
      if (!_isCurrentRuntime(session, generation)) {
        await languageServer.close();
        return;
      }

      final rootWorkspaceUri = Uri.directory(workspace.workspaceFolder);
      final editorRootUri = resolveEditorRootUri(
        rootWorkspaceUri,
        packageRoot,
      );
      final languageServerClient = LanguageServerClient(
        languageServer: languageServer,
        rootWorkspaceUri: rootWorkspaceUri,
        editorRootUri: editorRootUri,
        workspaceChangeEvents: session.repository.workspaceResourceApi.changeEvents,
        documentEditsHandler: (filePath, edits) async {
          if (!_isCurrentRuntime(session, generation)) {
            return;
          }
          final tab = session.tabs.getTab(filePath);
          if (tab is WorkspaceCodeMirrorTab) {
            await tab.applyEdits(edits);
          } else {
            final file = session.repository.root.getFile(filePath);
            await file.writeContent(
              LanguageServerClient.applyEdits(await file.readContent(), edits),
            );
          }
        },
        displayFileHandler: (uri) {
          if (!_isCurrentRuntime(session, generation)) {
            return Future.value();
          }
          final workspacePath = relativePathWithinWorkspace(
            uri,
            rootWorkspaceUri,
          );
          return workspacePath == null
              ? session.tabs.openSystemFile(uri)
              : session.tabs.openWorkspaceFile(workspacePath);
        },
      );
      if (!_isCurrentRuntime(session, generation)) {
        await languageServerClient.dispose();
        await languageServer.close();
        return;
      }

      session.attachLanguageServer(
        server: languageServer,
        client: languageServerClient,
        projectRoot: packageRoot,
      );
    } catch (error, stackTrace) {
      if (!_isCurrentRuntime(session, generation)) {
        return;
      }
      session.analyzerStatus.markUnavailable();
      session.events.dispatch(
        LogEvent(
          'Analyzer initialization failed.',
          level: Level.SEVERE,
          error: error,
          stackTrace: stackTrace,
        ),
      );
    }
  }

  /// Reflects a freshly minted session id in the address bar without pushing a
  /// new history entry, so back navigation does not land on the bare URL.
  void _writeSessionIdToUrl(ProjectRequest request, int sessionId) {
    final query = {...request.query, QueryParameters.sessionId: '$sessionId'};
    final search = Uri(queryParameters: query).query;
    web.window.history.replaceState(null, '', search.isEmpty ? web.window.location.pathname : '?$search');
  }

  void _resetWorkspace(ProjectRequest request) {
    if (_isInitializingWorkspace) {
      return;
    }
    final newSearch = request.search;
    if (web.window.location.search != newSearch) {
      web.window.history.pushState(null, '', newSearch.isEmpty ? web.window.location.pathname : newSearch);
    }
    // Examples infer Dart or Flutter while keeping the selected release channel.
    unawaited(_loadProject(Uri.base.replace(queryParameters: request.query), preferredSdkChannel: _currentSdk.channel));
  }

  void _openDefaultSample() {
    final uri = Uri(
      queryParameters: {
        QueryParameters.sample: Examples.defaultExample.id,
        if (_isEmbedMode) QueryParameters.embed: 'true',
      },
    );
    _resetWorkspace(ProjectRequest.fromUri(uri));
  }

  WorkspaceSession? get _exportableSession {
    final session = _activeSession;
    if (_isInitializingWorkspace || session == null || identical(_exportingSession, session)) {
      return null;
    }
    return session;
  }

  Future<void> _exportArchive(WorkspaceSession session) async {
    if (!identical(_exportableSession, session) || !_isCurrent(session)) {
      return;
    }
    setState(() => _exportingSession = session);
    try {
      await exportSessionArchive(session, isStillCurrent: () => _isCurrent(session), download: component.downloadFile);
    } finally {
      if (mounted && identical(_exportingSession, session)) {
        setState(() => _exportingSession = null);
      }
    }
  }

  /// Rebuilds worker resources from a copy of the current workspace, keeping the snapshot.
  Future<void> _switchSdk(SdkInfo newSdk) async {
    final oldSession = _activeSession;
    if (oldSession == null || _isInitializingWorkspace || newSdk == _currentSdk) {
      return;
    }
    setState(() => _isInitializingWorkspace = true);
    try {
      await oldSession.tabs.saveAllTabs();
      final entrypoint = oldSession.preview.entrypoint;
      final mode = await RunMode.resolve(
        workspace: oldSession.repository.workspaceResourceApi,
        sdk: newSdk,
        entrypoint: entrypoint,
        modeOverride: oldSession.initialProject.request.mode,
      );
      if (!_isCurrent(oldSession)) {
        return;
      }
      final localApi = await oldSession.repository.copyFiles();
      if (!_isCurrent(oldSession)) {
        await localApi.dispose();
        return;
      }
      await _persistence.stop();
      final paths = oldSession.tabSnapshot;
      final activeFile = oldSession.tabs.activeFile;
      late final WorkspaceSession next;
      next = WorkspaceSession.create(
        component.createRepository(
          events: AppEventBus(),
          sdk: newSdk,
          taskStatus: TaskStatusController(),
          localApi: localApi,
          deferWorker: _isEmbedMode,
        ),
        initialProject: oldSession.initialProject,
        initialMode: mode,
        analyzerEnabled: _enableAnalyzer,
        entrypoint: entrypoint,
        onBeforeRun: _isEmbedMode ? () => _prepareEmbeddedRuntime(next) : null,
      );
      _embedRuntime?.observePreview(next.preview.containerElement);
      oldSession.preview.removeListener(_onPreviewStateChanged);
      next.preview.addListener(_onPreviewStateChanged);
      setState(() {
        _panels.applyInitialDefaults(
          previewRatio: next.initialProject.request.initialSplitRatio,
          showEditorNavigation: !_isEmbedMode || next.initialProject.request.files.toSet().length > 1,
          hints: next.initialProject.request.panels,
        );
        _activeSession = next;
        _workspacePreparationFailure = null;
      });
      unawaited(_initializeWorkspace(next, tabs: paths, activeFile: activeFile, projectId: _persistence.projectId));
      disposeAfterWorkspaceUnmount(context, oldSession.dispose);
    } catch (error) {
      if (!_isCurrent(oldSession)) {
        return;
      }
      setState(() {
        _isInitializingWorkspace = false;
        _workspacePreparationFailure = _WorkspaceFailure('SDK switch failed: $error');
      });
    }
  }

  @override
  Component build(BuildContext context) => AnalyzerConfiguration(
    enabled: _enableAnalyzer,
    child: _buildWorkspace(context),
  );

  TaskStatusController get _activeTaskStatus {
    final session = _activeSession;
    if (session == null || _loadingTasks.current?.isRunning == true) {
      return _loadingTasks;
    }
    return session.taskStatus;
  }

  Component _buildWorkspace(BuildContext context) {
    final session = _activeSession;
    if (session == null) {
      return div(
        classes: 'app-shell',
        [
          if (_persistence.notice case final notice?) PersistenceNoticeBanner(notice: notice),
          _buildAppBar(),
          div(classes: 'app-workspace-container', [
            div(classes: 'app-workspace', [
              if (_failedRestoreUri case final uri?)
                div(
                  classes: 'restore-project-failure',
                  attributes: const {'role': 'alert'},
                  [
                    const h2([.text('Restoring your project failed.')]),
                    const p([
                      .text(
                        'Start fresh to load the original project. Your previous work will remain in your saved history.',
                      ),
                    ]),
                    button(
                      onClick: () => unawaited(_loadProject(uri, startFresh: true)),
                      const [.text('Start fresh')],
                    ),
                  ],
                )
              else if (_workspacePreparationFailure case final failure?)
                ErrorDialog(errorMessage: failure.message, onOpenDefaultSample: _openDefaultSample)
              else
                _buildPendingWorkspace(),
            ]),
            _buildStatusBar(),
          ]),
          if (_isShortcutsOpen)
            ShortcutsDialog(
              key: const ValueKey('footer-shortcuts-dialog'),
              onClose: () => setState(() => _isShortcutsOpen = false),
            ),
        ],
      );
    }
    return div(
      classes: 'app-shell',
      [
        if (_persistence.notice case final notice?) PersistenceNoticeBanner(notice: notice),
        _buildAppBar(showNavigation: true),
        ListenableBuilder(
          // Replacing the session must unmount its editors, including CodeMirror
          // NodeContainers. Starting a load keeps the existing subtree intact.
          key: ValueKey(session),
          listenable: session.tabs,
          builder: (context) {
            final editor = EditorShell(
              openTabs: session.tabs.openTabs,
              activeFile: session.tabs.activeFile,
              editorOverlay: _buildEditorOverlay(session),
              onSwitchFile: session.tabs.switchFile,
              onCloseFile: session.tabs.closeFile,
              bottomPanel: _buildBottomPanel(session),
              contextMenu: session.contextMenu,
              panelController: _panels,
            );
            return div(classes: 'app-workspace-container', [
              div(classes: 'app-workspace', [
                WorkspaceLayout(
                  fileTree: _buildFileTree(session),
                  editor: editor,
                  preview: _buildPreviewPanel(session),
                  panels: _panels,
                  showOutput: _selectedSmallScreenTab == .output,
                ),
              ]),
              _buildStatusBar(statusMessage: session.tabs.errorMessage ?? session.tabs.warningMessage),
            ]);
          },
        ),
        ListenableBuilder(
          listenable: session.contextMenu,
          builder: (context) => ContextMenu(
            key: const ValueKey('active-context-menu'),
            x: session.contextMenu.x,
            y: session.contextMenu.y,
            items: session.contextMenu.items,
            isOpen: session.contextMenu.isOpen,
            onClose: session.contextMenu.hide,
          ),
        ),
        if (_isCommandPaletteOpen)
          CommandPalette.fromSession(
            key: const ValueKey('active-command-palette'),
            session: session,
            projectDir: _projectDir,
            actions: [
              ...allCommandActions,
              createExportProjectAction(_exportArchive),
            ],
            onClose: () {
              setState(() {
                _isCommandPaletteOpen = false;
              });
            },
          ),
        if (_isShortcutsOpen)
          ShortcutsDialog(
            key: const ValueKey('footer-shortcuts-dialog'),
            onClose: () => setState(() => _isShortcutsOpen = false),
          ),
      ],
    );
  }

  Component _buildAppBar({bool showNavigation = false}) => Component.fragment([
    PanelVisibility(
      id: 'app-bar-panel',
      visible: !_isEmbedMode,
      child: AppBar(
        isSmallScreen: !_isLargeScreen,
        onSelectExample: _isInitializingWorkspace
            ? null
            : (example) => _resetWorkspace(ProjectRequest.example(example.id)),
        onExportArchive: switch (_exportableSession) {
          final session? => () => unawaited(_exportArchive(session)),
          null => null,
        },
      ),
    ),
    // Navigation must remain reachable even when the app bar is hidden.
    if (showNavigation && !_isLargeScreen)
      ValueListenableBuilder(
        listenable: _panels.fileTreeListenable,
        builder: (_, fileTree) => SmallScreenTabBar(
          selectedTab: _selectedSmallScreenTab,
          isFileTreeExpanded: fileTree.isSplit,
          onToggleFileTree: _panels.toggleFileTree,
          onTabSelected: (tab) {
            _panels.closeSmallScreenFileTree();
            setState(() => _selectedSmallScreenTab = tab);
          },
        ),
      ),
  ]);

  Component _buildStatusBar({String? statusMessage}) => PanelVisibility(
    id: 'status-bar-panel',
    visible: !_isEmbedMode,
    child: Footer(
      taskStatus: _activeTaskStatus,
      statusMessage: statusMessage,
      isSmallScreen: !_isLargeScreen,
      currentSdk: _currentSdk,
      onSelectSdk: _isInitializingWorkspace ? null : _switchSdk,
      onOpenShortcuts: () {
        setState(() {
          _isShortcutsOpen = true;
          _isCommandPaletteOpen = false;
        });
      },
    ),
  );

  /// Keep the editor layout visible while the project source or saved state loads.
  Component _buildPendingWorkspace() {
    return WorkspaceLayout(
      fileTree: const aside(classes: 'file-tree', [
        div(classes: 'file-tree-header', [
          span(classes: 'file-tree-title', [.text('Explorer')]),
        ]),
        div(classes: 'file-tree-list', []),
      ]),
      editor: EditorShell(
        openTabs: const [],
        activeFile: '',
        editorOverlay: const .fragment([]),
        onSwitchFile: (_) {},
        onCloseFile: (_, {discardChanges = false}) => false,
        bottomPanel: const div(classes: 'bottom-panel', []),
        panelController: _panels,
      ),
      preview: const div(classes: 'preview-container', []),
      panels: _panels,
      showOutput: _selectedSmallScreenTab == .output,
    );
  }

  Component _buildBottomPanel(WorkspaceSession session) {
    return ListenableBuilder(
      listenable: session.diagnostics,
      builder: (context) => BottomPanel(
        panelController: _panels,
        diagnostics: session.diagnostics.diagnostics,
        hasMoreDiagnostics: session.diagnostics.hasMoreDiagnostics,
        console: session.console,
        events: session.events,
        onOpenDiagnostic: (fileName, diagnostic) {
          unawaited(
            session.diagnostics.openDiagnostic(fileName, diagnostic).catchError((Object _) {
              // The tab model has already reported the load failure.
            }),
          );
        },
      ),
    );
  }

  Component _buildEditorOverlay(WorkspaceSession session) {
    final activeTab = session.tabs.activeTab;

    return .fragment([
      if (activeTab case final tab? when !tab.origin.isReadOnly) ...[
        PubspecEditorActions(
          activeFile: session.tabs.activeFile,
          saveAllFiles: session.tabs.saveAllTabs,
          events: session.events,
          onPubGet: (workspacePath) => session.repository.pubGet(
            path: workspacePath,
            projectRoot: _projectDir,
          ),
        ),
        if (activeTab is CodeMirrorTab)
          MainEditorActions(
            activeFile: session.tabs.activeFile,
            getContent: () => activeTab.content,
            tabUpdates: activeTab.onUpdate,
            runAvailability: session.preview,
            onRun: (entrypointPath) => session.preview.runCode(entrypointPath),
          ),
      ],
      ErrorToast(
        key: const ValueKey('editor-error-toast'),
        events: session.events,
      ),
    ]);
  }

  Component _buildFileTree(WorkspaceSession session) {
    return ListenableBuilder(
      listenable: session.fileTree,
      builder: (context) => FileTreeView(
        state: session.fileTree.state,
        actions: session.fileTree.actions,
        onFileOpened: () {
          _panels.closeSmallScreenFileTree();
          if (!_isLargeScreen && _selectedSmallScreenTab != .code) {
            setState(() => _selectedSmallScreenTab = .code);
          }
        },
        contextMenu: session.contextMenu,
      ),
    );
  }

  Component _buildPreviewPanel(WorkspaceSession session) {
    return ListenableBuilder(
      listenable: session.preview,
      builder: (context) => PreviewContainer(
        preview: session.preview,
        taskStatus: session.taskStatus,
        activeFile: session.tabs.activeFile,
        workspacePreparationFailure: _workspacePreparationFailure?.message,
        onOpenConsole: () => _openConsole(session, reveal: _shownFailureLog(session)),
        initialDeviceMode: _isEmbedMode || !_isLargeScreen ? DeviceMode.current : DeviceMode.mobile,
      ),
    );
  }

  /// The log of the failure shown in the preview panel, matching the message
  /// [PreviewContainer] displays.
  LogEvent? _shownFailureLog(WorkspaceSession session) => switch (session.preview.state) {
    PreviewCompileError(:final log) => log,
    _ => _workspacePreparationFailure?.log,
  };

  /// Opens the console, scrolled to the first line of [reveal] when it is
  /// still displayed.
  void _openConsole(WorkspaceSession session, {LogEvent? reveal}) {
    if (!_isCurrent(session)) {
      return;
    }
    if (!_isLargeScreen && _selectedSmallScreenTab != SmallScreenTab.code) {
      setState(() {
        _selectedSmallScreenTab = SmallScreenTab.code;
      });
      context.binding.addPostFrameCallback(() {
        if (_isCurrent(session)) {
          session.events.dispatch(OpenConsoleEvent(reveal: reveal));
        }
      });
      return;
    }
    session.events.dispatch(OpenConsoleEvent(reveal: reveal));
  }

  void _handleGlobalKeyDown(web.KeyboardEvent event) {
    if (event.defaultPrevented || event.repeat) {
      return;
    }
    final isModifier = isMac ? event.metaKey : event.ctrlKey;
    if (isModifier && !event.altKey && !event.shiftKey && event.key == 'Enter') {
      event.preventDefault();
      _activeSession?.runOrHotReload();
    } else if (isModifier &&
        !event.altKey &&
        ((!event.shiftKey && (event.key == 'k' || event.key == 'K')) ||
            (event.shiftKey && (event.key == 'p' || event.key == 'P')))) {
      event.preventDefault();
      setState(() {
        _isCommandPaletteOpen = !_isCommandPaletteOpen;
        _isShortcutsOpen = false;
      });
    }
  }

  @override
  void dispose() {
    _panels.dispose();
    _embedMessages.dispose();
    _embedRuntime?.dispose();
    _resizeSubscription?.cancel();
    _keySubscription?.cancel();
    _persistence.removeListener(_onPersistenceChanged);
    _persistence.dispose();
    _loadGeneration++;
    _activeSession?.preview.removeListener(_onPreviewStateChanged);
    final session = _activeSession;
    unawaited(
      _persistence.closed.whenComplete(() => session?.dispose()).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        Logger('App').warning('App cleanup failed.', error, stackTrace);
      }),
    );
    _loadingTasks.dispose();
    super.dispose();
  }

  static List<StyleRule> get styles => [
    css('.restore-project-failure').styles(padding: .all(28.px)),
    css('.restore-project-failure button').styles(
      padding: .symmetric(vertical: 10.px, horizontal: 16.px),
      border: .all(color: colorPrimary, width: 1.px),
      radius: .circular(6.px),
      cursor: .pointer,
      color: colorOnPrimary,
      fontSize: 14.px,
      backgroundColor: colorPrimary,
    ),
    ...PersistenceNoticeBanner.styles,
    ...ContextMenu.styles,
    ...CommandPalette.styles,
    css('.app-shell').styles(
      display: .flex,
      width: 100.percent,
      height: 100.percent,
      minWidth: .zero,
      minHeight: .zero,
      flexDirection: .column,
    ),
    css('.app-workspace-container').styles(
      display: .flex,
      minWidth: .zero,
      minHeight: .zero,
      flexDirection: .column,
      flex: const Flex(grow: 1, basis: .zero),
    ),
    css('.app-workspace').styles(
      display: .flex,
      minWidth: .zero,
      minHeight: .zero,
      flex: const Flex(grow: 1, basis: .zero),
    ),
  ];
}

/// Source contents and resolved startup options, before workspace creation.
/// A saved entry additionally supplies its identity and previous editor tabs.
/// [request] is the URL that opened the project, which can differ from the
/// saved query in `file` params.
final class _LoadedProject {
  const _LoadedProject({
    required this.request,
    required this.initialState,
    required this.contents,
    this.saved,
  });

  final ProjectRequest request;
  final InitialProjectState initialState;
  final Project contents;
  final StoredProject? saved;
}

/// A failure shown in place of the workspace or preview, with the console
/// log that describes it, if any.
final class _WorkspaceFailure {
  const _WorkspaceFailure(this.message, {this.log});

  final String message;
  final LogEvent? log;
}
