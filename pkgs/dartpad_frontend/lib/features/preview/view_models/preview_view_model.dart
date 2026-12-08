// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dartpad/dartpad.dart';
import 'package:jaspr/jaspr.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import '../../bottom_panel/models/console_entry.dart';
import '../../shared/app_event_bus.dart';
import '../../shared/events/log_event.dart';
import '../../shared/run_availability.dart';
import '../../shared/task_status.dart';
import '../../workspace/data/workspace_repository.dart';
import '../models/compiler_error_file.dart';
import '../models/preview_exceptions.dart';
import '../models/preview_sandbox.dart';
import '../models/preview_state.dart';
import '../models/run_mode.dart';

/// Coordinates UI state and synchronization around the SDK-owned compiler/runtime.
interface class PreviewViewModel extends ChangeNotifier implements RunAvailability {
  /// Starts with an [initialMode] for the SDK and entrypoint.
  ///
  /// A null [modeOverride] allows inference on subsequent runs; a value keeps
  /// the explicit query mode in effect.
  PreviewViewModel({
    required WorkspaceRepository workspaceRepository,
    required AppEventBus eventBus,
    required RunMode initialMode,
    Future<PreviewSandbox> Function(web.Element, {required Uri assetBaseUrl})? createSandbox,
    Future<void> Function()? onSaveAll,
    Future<void> Function()? onBeforeRun,
    String? initialEntrypoint,
    RunMode? modeOverride,
  }) : this._(
         workspaceRepository,
         eventBus,
         createSandbox,
         onSaveAll,
         onBeforeRun,
         initialEntrypoint,
         modeOverride,
         initialMode,
       );

  PreviewViewModel._(
    this._workspaceRepository,
    this._eventBus,
    this._createSandbox,
    this._onSaveAll,
    this._onBeforeRun,
    this._entrypoint,
    this._modeOverride,
    this._previewMode,
  ) {
    // Run availability also changes when startup prerequisites finish, even
    // when automatic startup is skipped and the preview stays in its initial state.
    _hadBlockingTask = _workspaceRepository.taskStatus.hasBlockingPreviewTask;
    _workspaceRepository.taskStatus.addListener(_onTaskStatusChanged);
  }

  String? _entrypoint;
  String? get entrypoint => _entrypoint;
  final RunMode? _modeOverride;

  String? _sourceCodeEntrypoint;

  /// Remove the injected-source entrypoint and its mode handling when
  /// legacy postMessage source injection is removed.
  /// Uses source-based mode inference for the host's single-file snippet.
  /// Subsequent runs re-read saved editor contents so edits can change modes.
  void useInjectedSource(String sourceCode) {
    _sourceCodeEntrypoint = _entrypoint;
    if (_sandbox == null) {
      _previewMode = _modeOverride ?? RunMode.forSourceCode(sourceCode);
      notifyListeners();
    }
  }

  /// Runs the selected entrypoint, optionally as part of automatic startup.
  Future<void> runCurrent({bool autoStart = false}) async {
    final path = _entrypoint;
    if (path != null) {
      await runCode(path, autoStart: autoStart);
    }
  }

  final WorkspaceRepository _workspaceRepository;
  final AppEventBus _eventBus;
  final Future<PreviewSandbox> Function(web.Element, {required Uri assetBaseUrl})? _createSandbox;
  final Future<void> Function()? _onSaveAll;
  final Future<void> Function()? _onBeforeRun;

  final web.Element _container = web.document.createElement('div')..className = 'preview';

  /// The DOM element in which the preview sandbox is mounted.
  web.Element get containerElement => _container;

  PreviewState _state = PreviewInitial();

  /// The current preview lifecycle state.
  PreviewState get state => _state;

  RunMode _previewMode;

  /// The mode selected for the current or most recent preview launch.
  RunMode get previewMode => _previewMode;

  final List<ConsoleEntry> _appLogs = [];

  /// Console entries emitted by the running Dart application.
  List<ConsoleEntry> get appLogs => List.unmodifiable(_appLogs);
  PreviewSandbox? _sandbox;
  String? _runningPath;
  RunMode? _runningMode;

  /// Whether the last launch's `main()` threw synchronously. The SDK then
  /// treats the sandbox as never run, so it cannot be hot restarted.
  bool _mainThrew = false;
  final List<StreamSubscription<String>> _subscriptions = [];
  bool _disposed = false;
  int _operationId = 0;
  late bool _hadBlockingTask;

  void _onTaskStatusChanged() {
    final blocked = _workspaceRepository.taskStatus.hasBlockingPreviewTask;
    if (blocked != _hadBlockingTask) {
      _hadBlockingTask = blocked;
      notifyListeners();
    }
  }

  bool get _launchBlocked => _disposed || _workspaceRepository.taskStatus.hasBlockingPreviewTask;

  /// Whether an explicitly supplied entrypoint can be launched now.
  @override
  bool get canRun => !_launchBlocked && (_state.allowsStart || _state.allowsRestart);

  /// Whether a new preview launch can be started.
  bool get canStart => _entrypoint != null && !_launchBlocked && _state.allowsStart;

  /// Whether the running preview can be restarted.
  bool get canRestart => !_launchBlocked && _state.allowsRestart;

  /// Whether the running Flutter preview can be hot reloaded.
  bool get canHotReload => _previewMode == RunMode.flutter && canRestart;

  /// Whether the current preview operation or sandbox can be stopped.
  bool get canStop => !_disposed && _state.allowsStop && (_state.isTransitioning || _sandbox != null);

  /// Whether a Flutter preview is running, restarting, or hot reloading.
  bool get isRunning => _state.hasActivePreview;
  bool _current(int id) => !_disposed && id == _operationId;

  Future<void> _saveAndFlush() async {
    await _onSaveAll?.call();
    await _workspaceRepository.flush();
  }

  /// Runs [entrypoint] in the requested [mode].
  ///
  /// Without an override, infer the mode from the SDK and the entrypoint's
  /// location relative to its nearest package root. Host-injected snippets
  /// instead infer their mode from the saved source code.
  Future<void> runCode(String entrypoint, {RunMode? mode, bool autoStart = false}) async {
    if (!canRun) {
      return;
    }
    _entrypoint = entrypoint;
    final id = ++_operationId;
    final restart = canRestart;
    final action = restart ? PreviewLaunchAction.restart : PreviewLaunchAction.start;
    final kind = restart ? TaskKind.restartingPreview : TaskKind.startingPreview;
    final task = _workspaceRepository.taskStatus.startTask(kind, blocksPreview: true);
    _state = restart
        ? PreviewRestarting(entrypoint, autoStart: autoStart)
        : PreviewStarting(entrypoint, autoStart: autoStart);
    _appLogs.clear();
    notifyListeners();
    try {
      await _onBeforeRun?.call();
      if (!_current(id)) {
        return;
      }
      await _saveAndFlush();
      if (!_current(id)) {
        return;
      }
      final entrypointExists = await _workspaceRepository.workspaceResourceApi.fileExist(entrypoint);
      if (!_current(id)) {
        return;
      }
      if (!entrypointExists) {
        throw PreviewEntrypointException('Entry point "$entrypoint" not found.');
      }
      final runMode =
          mode ??
          _modeOverride ??
          (_sourceCodeEntrypoint == entrypoint
              ? RunMode.forSourceCode(await _workspaceRepository.workspaceResourceApi.readFileAsText(entrypoint))
              : await _workspaceRepository.runModeFor(entrypoint));
      if (!_current(id)) {
        return;
      }
      if (runMode == RunMode.flutter && !_workspaceRepository.sdk.isFlutter) {
        throw const FormatException('Flutter mode requires a Flutter SDK.');
      }
      // Set routing before run(), which may emit output before its future completes.
      _previewMode = runMode;
      final reuse = _sandbox != null && !_mainThrew && _runningPath == entrypoint && _runningMode == runMode;
      if (!reuse) {
        await _closeSandbox();
        if (!_current(id)) {
          return;
        }
        final PreviewSandbox sandbox;
        final createSandbox = _createSandbox;
        if (createSandbox != null) {
          sandbox = await createSandbox(_container, assetBaseUrl: _workspaceRepository.assetBaseUrl);
        } else {
          final workspace = await _workspaceRepository.readyWorkspace;
          if (!_current(id)) {
            return;
          }
          sandbox = await IframePreviewSandbox.create(
            _container,
            assetBaseUrl: _workspaceRepository.assetBaseUrl,
            workspace: workspace,
          );
        }
        if (!_current(id)) {
          await sandbox.close();
          return;
        }
        _sandbox = sandbox;
        _attachOutput(sandbox);
      }
      final sandbox = _sandbox!;
      if (!sandbox.modes.contains(runMode.mode)) {
        throw FormatException('This SDK does not support ${runMode.mode} mode.');
      }
      _eventBus.dispatch(
        LogEvent('Compiling and ${reuse ? 'restarting' : 'running'} $entrypoint (${runMode.mode})...'),
      );
      final result = await _workspaceRepository.taskStatus.runTask(
        TaskKind.compilingApplication,
        () => _guardMainThrow(() => reuse ? sandbox.hotRestart() : sandbox.run(entrypoint, mode: runMode.mode)),
        blocksPreview: true,
      );
      if (!_current(id)) {
        return;
      }
      if (result.log.isNotEmpty) {
        _eventBus.dispatch(LogEvent(result.log));
      }
      _runningPath = entrypoint;
      _runningMode = runMode;
      _state = switch (runMode) {
        RunMode.flutter => PreviewRunning(entrypoint),
        RunMode.console => PreviewDartReady(entrypoint),
      };
      task.succeed();
    } catch (error, stack) {
      if (!_current(id)) {
        return;
      }
      final log = LogEvent('Run failed', level: Level.SEVERE, error: error, stackTrace: stack);
      _eventBus.dispatch(log);
      _state = PreviewCompileError(
        entrypoint,
        _previewFailureMessage(error),
        action: action,
        failedTask: error is CompilationFailedException ? TaskKind.compilingApplication : kind,
        log: log,
      );
      try {
        await _closeSandbox();
      } catch (cleanupError, cleanupStack) {
        _eventBus.dispatch(
          LogEvent(
            'Preview cleanup failed',
            level: Level.SEVERE,
            error: cleanupError,
            stackTrace: cleanupStack,
          ),
        );
      } finally {
        task.fail();
      }
    } finally {
      if (!_current(id)) {
        task.cancel();
      }
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Recompiles and restarts the currently running entrypoint.
  Future<void> restartCode() async {
    if (!canRestart) {
      return;
    }
    final entrypoint = _runningPath;
    final mode = _runningMode;
    if (entrypoint == null || mode == null) {
      return;
    }
    await runCode(entrypoint, mode: mode);
  }

  /// Hot reloads changes into the running Flutter preview.
  Future<void> hotReloadCode() async {
    if (!canHotReload || _sandbox == null) {
      return;
    }
    final id = ++_operationId;
    final entrypoint = _runningPath!;
    final sandbox = _sandbox!;
    final task = _workspaceRepository.taskStatus.startTask(TaskKind.hotReload, blocksPreview: true);
    _state = PreviewHotReloading(entrypoint);
    notifyListeners();
    try {
      await _saveAndFlush();
      if (!_current(id)) {
        return;
      }
      final result = await _workspaceRepository.taskStatus.runTask(
        TaskKind.compilingChanges,
        sandbox.hotReload,
        blocksPreview: true,
      );
      if (!_current(id)) {
        return;
      }
      _eventBus.dispatch(LogEvent(result.log));
      task.succeed();
    } catch (error, stack) {
      if (!_current(id)) {
        return;
      }
      _eventBus.dispatch(
        LogEvent(
          'Hot reload failed',
          level: error is HotReloadRejectedException ? Level.WARNING : Level.SEVERE,
          error: error,
          stackTrace: stack,
        ),
      );
      task.fail();
    } finally {
      if (_current(id)) {
        _state = PreviewRunning(entrypoint);
        notifyListeners();
      } else {
        task.cancel();
      }
    }
  }

  Future<void>? _stopping;

  /// Stops the current preview and completes after its resources are closed.
  Future<void> stopCode() {
    if (_disposed) {
      return Future.value();
    }
    final stopping = _stopping;
    if (stopping != null) {
      return stopping;
    }

    final completer = Completer<void>();
    _stopping = completer.future;
    unawaited(
      _stopCodeOnce().then(completer.complete, onError: completer.completeError).whenComplete(() {
        _stopping = null;
      }),
    );
    return completer.future;
  }

  Future<void> _stopCodeOnce() async {
    final id = ++_operationId;
    final task = _workspaceRepository.taskStatus.startTask(TaskKind.stoppingPreview, blocksPreview: true);
    _state = PreviewStopping();
    notifyListeners();
    try {
      await _closeSandbox();
      if (!_current(id)) {
        task.cancel();
        return;
      }
      _state = PreviewInitial();
      task.succeed();
    } catch (error, stack) {
      if (!_current(id)) {
        task.cancel();
        return;
      }
      _eventBus.dispatch(LogEvent('Stop failed', level: Level.SEVERE, error: error, stackTrace: stack));
      _state = PreviewInitial();
      task.fail();
    } finally {
      if (!_disposed) {
        notifyListeners();
      }
    }
  }

  /// Runs [launch]. A sync throw from `main()` rejects with [ExecutionFailedException];
  /// report it as app output, like an uncaught async error.
  /// Remove once the DartPad SDK no longer rejects on sync throws.
  Future<({String log})> _guardMainThrow(Future<({String log})> Function() launch) async {
    _mainThrew = false;
    try {
      return await launch();
    } on ExecutionFailedException catch (error) {
      _mainThrew = true;
      if (_disposed) {
        return (log: '');
      }
      final message = 'Error: ${error.message}';
      if (_previewMode == RunMode.flutter) {
        _eventBus.dispatch(LogEvent('[app] $message', level: Level.SEVERE));
      } else {
        _appLogs.add(ConsoleEntry(message: message, level: Level.SEVERE));
        notifyListeners();
      }
      return (log: '');
    }
  }

  void _attachOutput(PreviewSandbox sandbox) {
    void output(String message, Level level) {
      if (_disposed || !identical(_sandbox, sandbox)) {
        return;
      }
      if (_previewMode == RunMode.flutter ||
          message.startsWith('Starting application from') ||
          message.startsWith('Hot restarting application from')) {
        _eventBus.dispatch(LogEvent('[app] $message', level: level));
      } else {
        _appLogs.add(ConsoleEntry(message: message, level: level));
        notifyListeners();
      }
    }

    void streamError(String streamName, Object error, StackTrace stackTrace) {
      output('$streamName stream failed: $error', Level.SEVERE);
    }

    _subscriptions.addAll([
      sandbox.console.listen(
        (message) => output(message, Level.INFO),
        onError: (Object error, StackTrace stackTrace) => streamError('Console', error, stackTrace),
      ),
      sandbox.errors.listen(
        (message) => output(message, Level.SEVERE),
        onError: (Object error, StackTrace stackTrace) => streamError('Error', error, stackTrace),
      ),
    ]);
  }

  Future<void>? _closingSandbox;

  Future<void> _closeSandbox() => _closingSandbox ??= _closeSandboxOnce();

  Future<void> _closeSandboxOnce() async {
    try {
      final sandbox = _sandbox;
      _sandbox = null;
      _runningPath = null;
      _runningMode = null;
      final subscriptions = List.of(_subscriptions);
      _subscriptions.clear();
      try {
        for (final subscription in subscriptions) {
          try {
            await subscription.cancel();
          } catch (error, stack) {
            _eventBus.dispatch(
              LogEvent(
                'Preview output subscription cleanup failed',
                level: Level.WARNING,
                error: error,
                stackTrace: stack,
              ),
            );
          }
        }
      } finally {
        await sandbox?.close();
      }
    } finally {
      _closingSandbox = null;
    }
  }

  Future<void>? _cleanup;

  /// Releases execution resources while leaving the view model reusable. The
  /// editor may activate again even while the retired sandbox is closing.
  Future<void> suspend({bool paused = false}) {
    _operationId++;
    _state = paused ? PreviewPaused() : PreviewInitial();
    // Also removes a sandbox whose asynchronous creation has not returned yet.
    _container.textContent = '';
    notifyListeners();
    return _closeSandbox();
  }

  /// Completes when resource cleanup triggered by [dispose] has finished.
  Future<void> get closed => _cleanup ?? Future.value();

  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _workspaceRepository.taskStatus.removeListener(_onTaskStatusChanged);
    _operationId++;
    _cleanup = _closeSandbox();
    unawaited(_cleanup);
    super.dispose();
  }
}

String _previewFailureMessage(Object error) {
  if (error is PreviewEntrypointException) {
    return error.message;
  }
  final file = error is CompilationFailedException ? compilerErrorFile(error.message) : null;
  final prefix = file == null ? '' : 'Error in "$file". ';
  return '${prefix}See the console for details.';
}
