// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:dartpad/dartpad.dart';
import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/app.dart';
import 'package:dartpad_frontend/app_styles.dart';
import 'package:dartpad_frontend/features/bottom_panel/views/bottom_panel.dart';
import 'package:dartpad_frontend/features/editor/codemirror/code_mirror_tab.dart';
import 'package:dartpad_frontend/features/editor/codemirror/codemirror_styles.dart';
import 'package:dartpad_frontend/features/editor/components/editor_shell.dart';
import 'package:dartpad_frontend/features/editor/components/editor_stack.dart';
import 'package:dartpad_frontend/features/editor/components/error_toast.dart';
import 'package:dartpad_frontend/features/editor/components/small_screen_tab_bar.dart';
import 'package:dartpad_frontend/features/filetree/file_tree_test_ids.dart';
import 'package:dartpad_frontend/features/preview/models/preview_state.dart';
import 'package:dartpad_frontend/features/preview/models/run_mode.dart';
import 'package:dartpad_frontend/features/preview/view/preview_container.dart';
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/events/error_toast_event.dart';
import 'package:dartpad_frontend/features/shared/events/log_event.dart';
import 'package:dartpad_frontend/features/shared/panel_presentation_state.dart';
import 'package:dartpad_frontend/features/shared/project_exceptions.dart';
import 'package:dartpad_frontend/features/shared/task_status.dart';
import 'package:dartpad_frontend/features/startup/project_loader.dart';
import 'package:dartpad_frontend/features/startup/project_source.dart';
import 'package:dartpad_frontend/features/startup/strip_unavailable_dependencies.dart';
import 'package:dartpad_frontend/features/workspace/data/workspace_repository.dart';
import 'package:dartpad_frontend/features/workspace/embed_runtime_controller.dart';
import 'package:dartpad_frontend/features/workspace/workspace_layout.dart';
import 'package:dartpad_frontend/sdks.g.dart';
import 'package:jaspr/dom.dart' show div;
import 'package:jaspr/jaspr.dart' show StatefulElement;
import 'package:jaspr_test/client_test.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import '../../dom_query_fixture.dart';
import '../../user_agent_fixture.dart';
import '../../worker_fixture.dart';
import '../persistence/persistence_fixture.dart';

import 'initial_project_state_test.dart' show contents;

void main() {
  TestWorker.captureAssetBaseUrl();
  final startupWorkerAssets = Uri.base.resolve('../../fixtures/startup_worker/');
  final String initialUrl = web.window.location.href;
  setUpAll(() async {
    final script = web.document.createElement('script') as web.HTMLScriptElement;
    final loaded = web.EventStreamProviders.loadEvent.forTarget(script).first;
    script.src = 'packages/codemirror_dart/assets/codemirror-dart.bundle.min.js';
    web.document.head!.appendChild(script);
    await loaded;
  });

  // Reset href so that query parameters don't leak between tests
  tearDown(() {
    web.window.history.replaceState(null, '', initialUrl);
    web.window.localStorage.removeItem('dartpad:sample');
  });

  for (final (device, userAgent, enableAnalyzer) in [
    ('mobile', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148 Safari/604.1', false),
    ('desktop', 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/130.0 Safari/537.36', true),
  ]) {
    testClient('analyzer startup follows the $device browser policy', (tester) async {
      setUserAgent(userAgent);
      final worker = await DartPadSdk(assetBaseUrl: startupWorkerAssets).dedicatedWorker();
      addTearDown(worker.close);
      final workspace = await worker.createWorkspace();
      late WorkspaceRepository repository;
      final analyzerAttempt = Completer<void>();
      final logs = <LogEvent>[];
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?file=README.md'),
          // No entrypoint: preparation reaches analyzer startup without a preview run.
          loadSource: (_) async => contents({'README.md': '# Project'}),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            final subscription = events.on<LogEvent>().listen((event) {
              logs.add(event);
              if (event.message == 'Analyzer initialization failed.' && !analyzerAttempt.isCompleted) {
                // Only an actual startup attempt fails in this fixture.
                analyzerAttempt.complete();
              }
            });
            addTearDown(subscription.cancel);
            return repository = WorkspaceRepository(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              workspaceResourceApi: localApi!,
              workspaceFuture: Future.value(workspace),
            );
          },
        ),
      );
      await pumpEventQueue();
      if (enableAnalyzer) {
        await analyzerAttempt.future.timeout(const Duration(seconds: 5));
      }
      expect(web.document.querySelector('.editor-tab-name')?.textContent, 'README.md');
      expect(await repository.readyWorkspace, same(workspace));
      // Observe the worker boundary directly, independently of tasks and logs.
      expect(await workspace.readFileAsText('analyzer-start-requests'), enableAnalyzer ? '1' : '0');
      expect(
        repository.taskStatus.entries.any((entry) => entry.kind == TaskKind.startingAnalyzer),
        enableAnalyzer,
      );
      expect(logs.any((event) => event.message == 'Analyzer initialization failed.'), enableAnalyzer);
      expect(web.document.querySelectorAll('.bottom-panel [role="tab"]').length, enableAnalyzer ? 2 : 0);
      expect(web.document.querySelector('.bottom-panel-console-header'), enableAnalyzer ? isNull : isNotNull);
      if (!enableAnalyzer) {
        expect(web.document.querySelector('.app-footer')!.textContent, isNot(contains('Starting analyzer')));
        expect(web.document.querySelector('.app-footer .task-status-icon.running'), isNull);
      }
    });
  }

  testClient('waits for project resolution before creating the correct SDK worker and opens initial tabs', (
    tester,
  ) async {
    final download = Completer<Project>();
    WorkspaceRepository? created;
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?file=README.md&file=lib/main.dart'),
        loadSource: (_) => download.future,
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
          expect(sdk.isFlutter, isFalse);
          expect(deferWorker, isFalse);
          return created = WorkspaceRepository(
            events: events,
            taskStatus: taskStatus,
            sdk: sdk,
            workspaceResourceApi: localApi!,
            workspaceFuture: Completer<Workspace>().future,
          );
        },
      ),
    );
    await pumpEventQueue();
    expect(created, isNull);
    expect(web.document.querySelector('.editor-shell .editor-area'), isNotNull);
    expect(web.document.querySelector('.editor-tab-bar'), isNotNull);
    expect(web.document.body!.textContent, isNot(contains('Loading project')));
    expect(web.document.querySelector('.app-shell > .task-status-anchor'), isNull);
    expect(web.document.querySelector('.app-footer .task-status-trigger'), isNotNull);
    download.complete(
      contents({'README.md': '# Project', 'lib/main.dart': 'void main() {}', 'pubspec.yaml': 'name: demo'}),
    );
    await pumpEventQueue();
    expect(created, isNotNull);
    expect(await created!.workspaceResourceApi.fileExist('lib/main.dart'), isTrue);
    final tabs = web.document.querySelectorAll('.editor-tab-name');
    expect([for (var i = 0; i < tabs.length; i++) tabs.item(i)!.textContent], ['README.md', 'main.dart']);
    expect(web.document.querySelector('.editor-tab.active')!.textContent, contains('README.md'));
    expect(web.document.querySelector('.app-shell > .task-status-anchor'), isNull);
    expect(web.document.querySelector('.app-footer .task-status-trigger'), isNotNull);
  });

  testClient('invalid SDK version shows an actionable error without starting a worker', (tester) async {
    var created = false;
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?sdk=dart:0.0.0'),
        loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
          created = true;
          throw StateError('Must not create a worker');
        },
      ),
    );
    await pumpEventQueue();
    expect(created, isFalse);
    expect(web.document.body!.textContent, contains('SDK not available: dart:0.0.0'));
  });

  testClient('reports stripped import dependencies as warnings before resolving', (tester) async {
    final project = contents({
      'pubspec.yaml': 'name: demo\ndev_dependencies:\n  flutter_goldens:\n    path: ../../script/flutter_goldens\n',
    });
    stripUnavailableDependencies(project);
    final logs = <LogEvent>[];
    WorkspaceRepository? repository;
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?package=demo'),
        loadSource: (_) async => project,
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
          final subscription = events.on<LogEvent>().listen(logs.add);
          addTearDown(subscription.cancel);
          return repository = WorkspaceRepository(
            events: events,
            sdk: sdk,
            taskStatus: taskStatus,
            workspaceResourceApi: localApi!,
            workspaceFuture: Completer<Workspace>().future,
          );
        },
      ),
    );
    await pumpEventQueue();
    expect(logs, hasLength(2));
    expect(logs.every((log) => log.level == Level.WARNING), isTrue);
    expect(logs.first.message, contains('Dependency "flutter_goldens"'));
    expect(logs.first.message, contains('outside the imported workspace'));
    expect(logs.last.message, contains('Created pubspec.original.dartpad.yaml'));
    expect(
      await repository!.workspaceResourceApi.readFileAsText('pubspec.yaml'),
      contains(
        '# flutter_goldens: # removed by DartPad from dev_dependencies because it uses relative path '
        '"../../script/flutter_goldens", which is outside the imported workspace.',
      ),
    );
  });

  group('panel layout retention', () {
    Future<void> mountApp(
      ClientTester tester, {
      required int width,
      bool embed = true,
      List<String> files = const [],
      Completer<Project>? download,
      int split = 70,
      List<String> panelHints = const [],
    }) async {
      final originalWidth = _getOwnPropertyDescriptor(web.window, 'innerWidth'.toJS);
      addTearDown(() async {
        tester.binding.detachRootComponent();
        await pumpEventQueue();
        if (originalWidth == null) {
          web.window.delete('innerWidth'.toJS);
        } else {
          _defineProperty(web.window, 'innerWidth'.toJS, originalWidth);
        }
      });
      await _resizeWindow(width);
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri(
            queryParameters: {
              'embed': '$embed',
              'split': '$split',
              if (panelHints.isNotEmpty) 'panels': panelHints,
              if (files.isNotEmpty) 'file': files,
            },
          ),
          loadSource: (_) async => download != null
              ? download.future
              : contents({'lib/main.dart': 'void main() {}', 'README.md': '# Project'}),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
              WorkspaceRepository(
                events: events,
                sdk: sdk,
                taskStatus: taskStatus,
                workspaceResourceApi: localApi!,
                workspaceFuture: Completer<Workspace>().future,
              ),
        ),
      );
      await pumpEventQueue();
      if (download == null) {
        expect(web.document.querySelector('.cm-editor'), isNotNull);
      }
    }

    SplitPanelState splitState(bool Function(SplitPanel) matches) {
      final element = find
          .byType(SplitPanel)
          .evaluate()
          .singleWhere(
            (element) => matches(element.component as SplitPanel),
          );
      return (element as StatefulElement).state as SplitPanelState;
    }

    SplitPanelState fileTreeSplit() => splitState((panel) => !panel.useRatio);
    SplitPanelState bottomSplit() => splitState((panel) => panel.isVertical);
    SplitPanelState previewSplit() => splitState((panel) => panel.useRatio && !panel.isVertical);

    Future<void> click(String selector) async {
      (web.document.querySelector(selector)! as web.HTMLButtonElement).click();
      await pumpEventQueue();
    }

    Future<void> openSecondFileViaDiagnostic() async {
      final bottomPanel = find.byType(BottomPanel).evaluate().single.component as BottomPanel;
      bottomPanel.onOpenDiagnostic(
        'README.md',
        const Diagnostic(
          line: 0,
          character: 0,
          message: 'Project documentation',
          severity: DiagnosticSeverity.info,
        ),
      );
      await pumpEventQueue();
    }

    Future<void> selectOutputTab() => click('.small-screen-tab-bar-tab:nth-child(2)');
    Future<void> selectCodeTab() => click('.small-screen-tab-bar-tab:first-child');

    void expectMobilePreview({required bool visible}) {
      final preview = web.document.querySelector('.preview-container')! as web.HTMLElement;
      expect(preview.style.display, isNot('none'));
      expect(web.window.getComputedStyle(preview).visibility, visible ? 'visible' : 'hidden');
      expect(preview.hasAttribute('inert'), !visible);
    }

    Future<void Function()> attachPreviewProbe() async {
      final preview = find.byType(PreviewContainer).evaluate().single.component as PreviewContainer;
      final frame = web.HTMLIFrameElement()..srcdoc = '<!doctype html><title>Preview probe</title>'.toJS;
      var loads = 0;
      final subscription = web.EventStreamProviders.loadEvent.forTarget(frame).listen((_) => loads++);
      addTearDown(subscription.cancel);
      final loaded = web.EventStreamProviders.loadEvent.forTarget(frame).first;
      preview.preview.containerElement.appendChild(frame);
      await loaded;
      final document = frame.contentDocument!;

      return () {
        expect(frame.isConnected, isTrue);
        // contentDocument is the active document in the iframe. A reload or
        // reattachment replaces it even if the iframe node stays the same.
        expect(frame.contentDocument!.isSameNode(document), isTrue);
        expect(loads, 1);
      };
    }

    for (final embed in [false, true]) {
      testClient('preview iframe survives Code and Output round trips: embed=$embed', (tester) async {
        await mountApp(tester, width: 600, embed: embed);
        await selectOutputTab();
        final expectPreviewAlive = await attachPreviewProbe();
        for (var i = 0; i < 3; i++) {
          await selectCodeTab();
          expectPreviewAlive();
          await selectOutputTab();
          expectPreviewAlive();
        }
      });

      testClient('preview iframe survives responsive layout changes: embed=$embed', (tester) async {
        await mountApp(tester, width: 1200, embed: embed);
        final expectPreviewAlive = await attachPreviewProbe();
        for (var i = 0; i < 2; i++) {
          await _resizeWindow(865);
          expectPreviewAlive();
          await selectOutputTab();
          expectPreviewAlive();
          await _resizeWindow(866);
          expectPreviewAlive();
          await _resizeWindow(390);
          await selectCodeTab();
          await _resizeWindow(1200);
          expectPreviewAlive();
        }
      });
    }

    void expectConsoleSelected() {
      expect(web.document.querySelector('.console-panel'), isNotNull);
      expect(
        web.document.querySelector('.bottom-panel [role="tab"][aria-selected="true"]')!.textContent,
        contains('Console'),
      );
      expect(bottomSplit().state, const Split(0.6));
      final editorArea = web.document.querySelector('.editor-area')! as web.HTMLElement;
      expect(editorArea.style.flexGrow, '0.6');
    }

    group('MobileDrawer', () {
      testClient('preserves the output', (tester) async {
        await mountApp(tester, width: 600, embed: false, files: ['lib/main.dart']);
        await selectOutputTab();
        final expectPreviewAlive = await attachPreviewProbe();
        final output = web.document.querySelector('.preview-container')!;
        final bounds = output.getBoundingClientRect();

        await click('.small-screen-file-tree-button');
        expectPreviewAlive();
        expect(web.document.querySelector('.preview-container')!.isSameNode(output), isTrue);
        expect(output.getBoundingClientRect().width, bounds.width);
        expect(output.getBoundingClientRect().left, bounds.left);

        await click('.file-tree-drawer-backdrop');
        expectPreviewAlive();
        expect(web.document.querySelector('.preview-container')!.isSameNode(output), isTrue);
        expect(output.getBoundingClientRect().width, bounds.width);
        expect(output.getBoundingClientRect().left, bounds.left);
        expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Output');
      });

      group('closes', () {
        Future<void> createFile(String folder) async {
          if (folder.isNotEmpty) {
            await click(testIdSelector(FileTreeTestIds.folderRow(folder)));
          }
          byRole<web.HTMLElement>('button', name: 'New file or folder').click();
          await pumpEventQueue();
          byRole<web.HTMLElement>('menuitem', name: 'New File').click();
          await pumpEventQueue();
          final input = byTestId<web.HTMLInputElement>(FileTreeTestIds.nameInput);
          input.value = 'created.dart';
          input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
          input.dispatchEvent(web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Enter', bubbles: true)));
          await pumpEventQueue();
          final path = folder.isEmpty ? 'created.dart' : '$folder/created.dart';
          expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), path);
          expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Code');
        }

        final closingVariants = <String, Future<void> Function()>{
          'on backdrop': () => click('.file-tree-drawer-backdrop'),
          'on Escape': () async {
            final drawer = web.document.getElementById('editor-file-tree')!;
            drawer.dispatchEvent(
              web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Tab', bubbles: true, cancelable: true)),
            );
            expect(drawer.contains(web.document.activeElement), isTrue);
            expect(web.document.activeElement, isNot(drawer));
            web.document.activeElement!.dispatchEvent(
              web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Escape', bubbles: true, cancelable: true)),
            );
          },
          'on toggle': () => click('.small-screen-file-tree-button'),
          'on file selection': () async {
            await click(testIdSelector(FileTreeTestIds.fileRow('README.md')));
            expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'README.md');
          },
          'on file creation in the root': () => createFile(''),
          'on file creation in a folder': () => createFile('lib'),
        };

        for (final embed in [false, true]) {
          for (final variant in closingVariants.entries) {
            testClient('${variant.key}: embed=$embed', (tester) async {
              await mountApp(tester, width: 600, embed: embed, files: ['lib/main.dart']);
              await selectOutputTab();
              final opener = web.document.querySelector('.small-screen-file-tree-button')! as web.HTMLButtonElement;
              opener.focus();
              await click('.small-screen-file-tree-button');
              final drawer = web.document.getElementById('editor-file-tree')!;
              expect(fileTreeSplit().state, const Split(200));
              expect(drawer.getAttribute('role'), 'dialog');
              expect(web.document.activeElement, drawer);
              expect(web.document.querySelector('.editor-shell-content')!.hasAttribute('inert'), isTrue);

              await variant.value();
              await pumpEventQueue();

              expect(fileTreeSplit().state, const LeftHidden(200));
              expect(drawer.hasAttribute('role'), isFalse);
              expect(web.document.querySelector('.file-tree-drawer-backdrop'), isNull);
              expect(web.document.querySelector('.editor-shell-content')!.hasAttribute('inert'), isFalse);
              expect(web.document.activeElement, opener);
            });
          }
        }
      });
    });

    for (final embed in [false, true]) {
      testClient('mobile file selection closes the file tree: embed=$embed', (tester) async {
        await mountApp(tester, width: 600, embed: embed, files: ['lib/main.dart']);
        expect(fileTreeSplit().state, const LeftHidden(200));
        expect(web.document.querySelector('.small-screen-file-tree-button')!.getAttribute('aria-expanded'), 'false');
        await click('.small-screen-file-tree-button');
        expect(fileTreeSplit().state, const Split(200));
        expect(web.document.querySelector('.small-screen-file-tree-button')!.getAttribute('aria-expanded'), 'true');
        // The small-screen toggle has the same name, so only look inside the tree.
        expect(byRoleOrNull('button', name: 'Hide file tree', within: byTestId(FileTreeTestIds.root)), isNull);
        await click('.small-screen-file-tree-button');
        expect(fileTreeSplit().state, const LeftHidden(200));
        expect(web.document.querySelector('.small-screen-file-tree-button')!.getAttribute('aria-expanded'), 'false');
        expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Code');
        await click('.small-screen-file-tree-button');
        final file = byTestId<web.HTMLElement>(FileTreeTestIds.fileRow('README.md'));
        file.click();
        await pumpEventQueue();
        expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'README.md');
        expect(fileTreeSplit().state, const LeftHidden(200));
        expect(web.document.querySelector('.small-screen-file-tree-button'), isNotNull);
        expect(byTestIdOrNull(FileTreeTestIds.rail), isNull);

        // Selecting the already active file also dismisses the tree.
        await click('.small-screen-file-tree-button');
        byTestId<web.HTMLElement>(FileTreeTestIds.fileRow('README.md')).click();
        await pumpEventQueue();
        expect(fileTreeSplit().state, const LeftHidden(200));

        await click('.small-screen-file-tree-button');
        await selectOutputTab();
        expectMobilePreview(visible: true);
        expect(fileTreeSplit().state, const LeftHidden(200));
        // Opening the drawer leaves Output mounted and selected underneath it.
        final expectPreviewAlive = await attachPreviewProbe();
        final preview = web.document.querySelector('.preview-container')!;
        await click('.small-screen-file-tree-button');
        expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Output');
        expect(web.document.querySelector('.preview-container')!.isSameNode(preview), isTrue);
        expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, 'none');
        expectPreviewAlive();
        expect(fileTreeSplit().state, const Split(200));
        await click('.file-tree-drawer-backdrop');
        expect(fileTreeSplit().state, const LeftHidden(200));
        expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Output');
        expectPreviewAlive();
        await click('.small-screen-file-tree-button');
        byTestId<web.HTMLElement>(FileTreeTestIds.fileRow('README.md')).click();
        await pumpEventQueue();
        expect(fileTreeSplit().state, const LeftHidden(200));
        expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Code');
        expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));
        expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'README.md');
        expectPreviewAlive();

        await _resizeWindow(minLargeScreenWidth.toInt());
        expect(web.document.querySelector('.small-screen-file-tree-button'), isNull);
        await _resizeWindow(minLargeScreenWidth.toInt() - 1);
        expect(web.document.querySelector('.small-screen-file-tree-button'), isNotNull);
        expect(fileTreeSplit().state, const LeftHidden(200));
      });
    }

    testClient('mobile file-tree button sits beside Code and Output without covering the editor', (tester) async {
      final styles = web.HTMLStyleElement()
        ..textContent = [
          ...appStyles,
          ...App.styles,
          ...WorkspaceLayout.styles,
          ...EditorShell.styles,
          ...EditorStack.styles,
          ...SmallScreenTabBar.styles,
          ...codemirrorStyles,
        ].map((rule) => rule.toCss()).join('\n');
      web.document.head!.appendChild(styles);
      addTearDown(() => web.document.head!.removeChild(styles));
      final download = Completer<Project>()
        ..complete(contents({'lib/main.dart': 'void main() {}\n${List.filled(19, '// Code').join('\n')}'}));
      await mountApp(tester, width: 390, embed: false, files: ['lib/main.dart'], download: download);
      expect(web.document.querySelector('.preview-content.mode-current'), isNotNull);
      final button = web.document.querySelector('.small-screen-file-tree-button')! as web.HTMLElement;
      expect(button.closest('.small-screen-tab-bar'), isNull);
      final codeTab = web.document.querySelector('.small-screen-tab-bar-tab')!.getBoundingClientRect();
      final editor = web.document.querySelector('.editor-stack')!.getBoundingClientRect();
      expect(button.getBoundingClientRect().right, lessThanOrEqualTo(codeTab.left));
      expect(button.getBoundingClientRect().bottom, lessThanOrEqualTo(editor.top));
      expect(button.getBoundingClientRect().width, 44);
      expect(button.getBoundingClientRect().height, 44);
      expect(web.document.querySelectorAll('.small-screen-tab-bar-tab').length, 2);
      expect(web.document.querySelector('.file-tree-floating-button'), isNull);
      List<String> toggleColors() {
        final style = web.window.getComputedStyle(button);
        return [style.color, style.backgroundColor];
      }

      final closedColors = toggleColors();
      await click('.small-screen-file-tree-button');
      expect(toggleColors(), isNot(closedColors));
      await click('.small-screen-file-tree-button');
      expect(toggleColors(), closedColors);
      expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Code');
      await _resizeWindow(1200);
      expect(web.document.querySelector('.preview-content.mode-mobile'), isNotNull);
      await _resizeWindow(390);
      expect(web.document.querySelector('.preview-content.mode-current'), isNotNull);
    });

    for (final embed in [false, true]) {
      testClient('file tabs return after resizing the mobile editor to desktop: embed=$embed', (tester) async {
        await mountApp(tester, width: 600, embed: embed, files: ['lib/main.dart', 'README.md']);
        expect(web.document.querySelector('.editor-tab-bar'), isNull);
        final editor = web.document.querySelector('.editor-tab-slot.active .cm-editor')!;
        final activePath = web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title');

        await _resizeWindow(1200);
        expect(web.document.querySelector('.editor-tab.active')!.getAttribute('title'), activePath);
        expect(web.document.querySelector('.editor-tab-slot.active .cm-editor')!.isSameNode(editor), isTrue);
        await click('.editor-tab[title="README.md"]');
        expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'README.md');

        await _resizeWindow(600);
        expect(web.document.querySelector('.editor-tab-bar'), isNull);
        expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'README.md');
      });
    }

    for (final width in [600, 1200]) {
      for (final (embed, hint) in [(true, ''), (true, '+tabs'), (false, '-tabs')]) {
        final singleFileBreadcrumbs = embed ? isNull : isNotNull;
        final singleFileTabBar = embed || width < minLargeScreenWidth ? isNull : isNotNull;
        testClient('single-file navigation follows open files: width=$width, embed=$embed, panels=$hint', (
          tester,
        ) async {
          await mountApp(tester, width: width, embed: embed, files: ['lib/main.dart'], panelHints: [hint]);
          expect(web.document.querySelector('button[aria-label="Show editor tabs"]'), isNull);
          expect(web.document.querySelector('button[aria-label="Collapse editor tabs"]'), isNull);
          expect(web.document.querySelector('.editor-tab-bar'), singleFileTabBar);
          expect(web.document.querySelector('.editor-breadcrumbs'), singleFileBreadcrumbs);

          await openSecondFileViaDiagnostic();

          expect(web.document.querySelector('button[aria-label="Show editor tabs"]'), isNull);
          expect(web.document.querySelector('button[aria-label="Collapse editor tabs"]'), isNull);
          expect(web.document.querySelector('.editor-tab-bar'), width < minLargeScreenWidth ? isNull : isNotNull);
          expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'README.md');
          expect(
            fileTreeSplit().state,
            embed || width < minLargeScreenWidth ? const LeftHidden(200) : const Split(200),
          );
        });

        if (width != 1200) {
          continue;
        }
        testClient('desktop file tabs switch and close opened files: embed=$embed, panels=$hint', (tester) async {
          await mountApp(tester, width: width, embed: embed, files: ['lib/main.dart'], panelHints: [hint]);
          await openSecondFileViaDiagnostic();
          expect(web.document.querySelector('.editor-tab.active')!.getAttribute('title'), 'README.md');
          (web.document.querySelector('.editor-tab[title="lib/main.dart"]')! as web.HTMLElement).click();
          await pumpEventQueue();
          expect(web.document.querySelector('.editor-tab.active')!.getAttribute('title'), 'lib/main.dart');
          expect(web.document.querySelector('.editor-breadcrumbs')!.getAttribute('title'), 'lib/main.dart');

          await click('button[aria-label="Close README.md"]');
          expect(web.document.querySelector('button[aria-label="Show editor tabs"]'), isNull);
          expect(web.document.querySelector('button[aria-label="Collapse editor tabs"]'), isNull);
          expect(web.document.querySelector('.editor-tab-bar'), singleFileTabBar);
          expect(web.document.querySelector('.editor-breadcrumbs'), singleFileBreadcrumbs);
          expect(web.document.querySelector('.editor-tab-slot.active .cm-editor'), isNotNull);
          expect(
            fileTreeSplit().state,
            embed ? const LeftHidden(200) : const Split(200),
          );
        });
      }

      for (final embed in [false, true]) {
        for (final files in [
          <String>[],
          ['lib/main.dart'],
          ['lib/main.dart', 'lib/main.dart'],
          ['lib/main.dart', 'README.md', 'lib/main.dart'],
        ]) {
          testClient('contextual navigation while loading and loaded: width=$width, embed=$embed, files=$files', (
            tester,
          ) async {
            final download = Completer<Project>();
            await mountApp(tester, width: width, embed: embed, files: files, download: download, split: 60);
            final showNavigation = !embed || files.toSet().length > 1;

            void expectLayout({required bool loaded}) {
              final smallScreen = web.window.innerWidth < minLargeScreenWidth;
              expect(web.document.querySelector('.workspace-layout.editor-shell-small'), isNull);
              expect(web.document.querySelector('.editor-shell.editor-shell-small'), smallScreen ? isNotNull : isNull);
              final tree = web.document.querySelector('.file-tree-panel')! as web.HTMLElement;
              expect(tree.style.display, embed || smallScreen ? 'none' : '');
              expect(byTestIdOrNull(FileTreeTestIds.rail), isNull);
              expect(
                web.document.querySelector('.editor-tab-bar'),
                showNavigation && !smallScreen ? isNotNull : isNull,
              );
              expect(
                web.document.querySelector('.editor-breadcrumbs'),
                loaded && showNavigation ? isNotNull : isNull,
              );
              expect(web.document.querySelector('.app-bar'), embed ? isNull : isNotNull);
              expect(web.document.querySelector('.app-footer'), embed ? isNull : isNotNull);
              expect(
                web.document.querySelector('.bottom-panel.collapsed'),
                loaded && (embed || width == 600) ? isNotNull : isNull,
              );
              expect(
                web.document.querySelectorAll('.bottom-panel [role="tab"]').length,
                loaded ? 2 : 0,
              );
              expect(fileTreeSplit().state, embed || smallScreen ? const LeftHidden(200) : const Split(200));
            }

            expectLayout(loaded: false);
            if (width == 1200) {
              expect(previewSplit().state, const Split(0.6));
            }
            download.complete(contents({'lib/main.dart': 'void main() {}', 'README.md': '# Project'}));
            await pumpEventQueue();
            expect(web.document.querySelector('.cm-editor'), isNotNull);
            expectLayout(loaded: true);
            await _resizeWindow(width == 1200 ? 600 : 1200);
            expectLayout(loaded: true);
            if (width == 600) {
              expect(previewSplit().state, const Split(0.6));
            }
          });
        }

        testClient('loading completion preserves panel interactions: width=$width, embed=$embed', (tester) async {
          final download = Completer<Project>();
          await mountApp(
            tester,
            width: width,
            embed: embed,
            download: download,
            split: 95,
            panelHints: ['-console,-problems,-preview,-filetree'],
          );
          final panels = (find.byType(EditorShell).evaluate().single.component as EditorShell).panelController;
          if (width == 1200) {
            final preview = find
                .byType(SplitPanel)
                .evaluate()
                .map((e) => e.component as SplitPanel)
                .singleWhere((panel) => panel.useRatio && !panel.isVertical);
            expect(preview.minValue, embed ? 0.05 : 0.3);
            expect(preview.maxValue, embed ? 0.95 : 0.85);
          }
          fileTreeSplit().split(235);
          panels.updatePreview(const RightCollapsed(0.62));
          await pumpEventQueue();
          bottomSplit().split(0.6);
          await pumpEventQueue();
          expect(bottomSplit().state, const Split(0.6));

          download.complete(contents({'lib/main.dart': 'void main() {}'}));
          await pumpEventQueue();
          expect(web.document.querySelector('.cm-editor'), isNotNull);
          expect(bottomSplit().state, const Split(0.6));
          expect(web.document.querySelector('.problems-panel'), isNotNull);
          await click('.bottom-panel [role="tab"]:nth-child(2)');
          expectConsoleSelected();
          expect(fileTreeSplit().state, const Split(235));
          expect(panels.preview, const RightCollapsed(0.62));
          expect(panels.editorNavigationListenable.value == PanelPresentationState.expanded, !embed);
          await _resizeWindow(width == 1200 ? 600 : 1200);
          expectConsoleSelected();
          expect(
            fileTreeSplit().state,
            width == 1200 ? const LeftHidden(235) : (embed ? const LeftHidden(200) : const LeftCollapsed(200)),
          );
          expect(panels.preview, const RightCollapsed(0.62));
        });
      }
    }

    for (final width in [600, 1200]) {
      for (final embed in [false, true]) {
        testClient('negative panel hints apply before and after loading: width=$width, embed=$embed', (tester) async {
          final download = Completer<Project>();
          await mountApp(
            tester,
            width: width,
            embed: embed,
            download: download,
            split: 60,
            panelHints: ['-console,-problems,-preview,-filetree,-appbar,-statusbar,-tabs,-tabbar'],
          );
          final panels = (find.byType(EditorShell).evaluate().single.component as EditorShell).panelController;
          void expectLayout({required bool loaded}) {
            expect(panels.preview, embed ? const RightHidden(0.6) : const RightCollapsed(0.6));
            expect(
              fileTreeSplit().state,
              embed || web.window.innerWidth < minLargeScreenWidth ? const LeftHidden(200) : const LeftCollapsed(200),
            );
            expect(bottomSplit().state, embed ? const RightHidden(0.75) : const RightCollapsed(0.75));
            expect(
              web.document.querySelectorAll('.bottom-panel [role="tab"]').length,
              loaded && !embed ? 2 : 0,
            );
            final smallScreen = web.window.innerWidth < minLargeScreenWidth;
            expect(web.document.querySelector('.editor-tab-bar'), embed || smallScreen ? isNull : isNotNull);
            expect(web.document.querySelector('.editor-breadcrumbs'), loaded && !embed ? isNotNull : isNull);
            expect(web.document.querySelector('button[aria-label="Show editor tabs"]'), isNull);
            expect(web.document.querySelector('.app-bar'), embed ? isNull : isNotNull);
            expect(web.document.querySelector('.app-footer'), embed ? isNull : isNotNull);
          }

          expectLayout(loaded: false);
          download.complete(contents({'lib/main.dart': 'void main() {}'}));
          await pumpEventQueue();
          expectLayout(loaded: true);
          await _resizeWindow(width == 600 ? 1200 : 600);
          expectLayout(loaded: true);
          if (width == 1200) {
            expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
            await selectOutputTab();
            expect(panels.preview, embed ? const RightHidden(0.6) : const RightCollapsed(0.6));
            expectMobilePreview(visible: true);
            await selectCodeTab();
          }
        });

        testClient('positive panel hints override contextual defaults: width=$width, embed=$embed', (tester) async {
          await mountApp(
            tester,
            width: width,
            embed: embed,
            panelHints: ['+console,+preview,+filetree,+appbar,+statusbar,+tabs,+tabbar'],
          );
          expect(fileTreeSplit().state, const Split(200));
          expect(bottomSplit().state, width == 600 && !embed ? const RightCollapsed(0.75) : const Split(0.75));
          expect(web.document.querySelectorAll('.bottom-panel [role="tab"]').length, 2);
          expect(web.document.querySelector('.console-panel'), width == 600 && !embed ? isNull : isNotNull);
          expect(
            web.document.querySelector('.editor-tab-bar'),
            embed || width < minLargeScreenWidth ? isNull : isNotNull,
          );
          expect(web.document.querySelector('.editor-breadcrumbs'), embed ? isNull : isNotNull);
          expect(web.document.querySelector('.app-bar'), embed ? isNull : isNotNull);
          expect(web.document.querySelector('.app-footer'), embed ? isNull : isNotNull);
          if (width == 1200) {
            expect(previewSplit().state, const Split(0.7));
          }
        });

        for (final hint in ['-console', '-console,+problems', '+problems,-console']) {
          testClient('$hint keeps available bottom tabs: width=$width, embed=$embed', (tester) async {
            await mountApp(tester, width: width, embed: embed, panelHints: [hint]);
            expect(web.document.querySelectorAll('.bottom-panel [role="tab"]').length, 2);
            final collapsed = embed ? hint == '-console' : width == 600;
            expect(bottomSplit().state, collapsed ? const RightCollapsed(0.75) : const Split(0.75));
            expect(web.document.querySelector('.problems-panel'), collapsed ? isNull : isNotNull);
            if (!collapsed) {
              expect(
                web.document.querySelector('.bottom-panel [aria-selected="true"]')!.textContent,
                startsWith('Problems'),
              );
            }
          });
        }
      }
    }

    testClient('editor overlay switches actions and shows errors across tab changes', (tester) async {
      final project = contents({'lib/main.dart': 'void main() {}', 'pubspec.yaml': 'name: demo'});
      await mountApp(
        tester,
        width: 1200,
        files: ['lib/main.dart', 'pubspec.yaml'],
        download: Completer<Project>()..complete(project),
      );
      expect(web.document.querySelector('.editor-stack > .main-editor-actions'), isNotNull);
      expect(web.document.querySelector('.pubspec-editor-actions'), isNull);

      (web.document.querySelector('.editor-tab[title="pubspec.yaml"]')! as web.HTMLElement).click();
      await pumpEventQueue();
      expect(web.document.querySelector('.main-editor-actions'), isNull);
      expect(web.document.querySelector('.editor-stack > .pubspec-editor-actions'), isNotNull);

      final toast = find.byType(ErrorToast).evaluate().single.component as ErrorToast;
      toast.events.dispatch(const ErrorToastEvent('Save failed'));
      await click('button[aria-label="Close pubspec.yaml"]');
      expect(web.document.querySelector('.editor-stack > .editor-error-toast')?.textContent, contains('Save failed'));
      expect(web.document.querySelector('.editor-stack > .main-editor-actions'), isNotNull);
      expect(web.document.querySelector('.pubspec-editor-actions'), isNull);
    });

    for (final width in [600, 1200]) {
      testClient('Run reveals a preview hidden by embed hints: width=$width', (tester) async {
        await mountApp(tester, width: width, files: ['lib/main.dart'], split: 60, panelHints: ['-preview']);
        final panels = (find.byType(EditorShell).evaluate().single.component as EditorShell).panelController;
        expect(panels.preview, const RightHidden(0.6));
        expect(web.document.querySelector('.small-screen-tab-bar'), width == 600 ? isNotNull : isNull);

        final run = web.document.querySelector('.main-editor-actions button')! as web.HTMLButtonElement;
        expect(run.disabled, isFalse);
        run.click();
        await pumpEventQueue();

        expect(panels.preview, const Split(0.6));
        final container = find.byType(PreviewContainer).evaluate().single.component as PreviewContainer;
        expect(container.preview.state, isA<PreviewStarting>());
        final preview = web.document.querySelector('.preview-container')! as web.HTMLElement;
        expect(preview.style.display, isNot('none'));
        expect(web.document.querySelector('.preview-container.collapsed'), isNull);
        if (width == 600) {
          expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
          expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, 'none');
          await selectCodeTab();
          expect(web.document.querySelector('.cm-editor'), isNotNull);
          expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));
        }
      });
    }

    testClient('mobile tabs allow switching with a preview hidden by embed hints', (tester) async {
      await mountApp(tester, width: 600, files: ['lib/main.dart'], split: 60, panelHints: ['-preview']);
      final panels = (find.byType(EditorShell).evaluate().single.component as EditorShell).panelController;
      expect(panels.preview, const RightHidden(0.6));
      expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
      expect(web.document.querySelector('.cm-editor'), isNotNull);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));

      await selectOutputTab();
      expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Output');
      expectMobilePreview(visible: true);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, 'none');

      // Mobile visibility follows the selected tab even if the desktop panel hides again.
      panels.updatePreview(const RightHidden(0.6));
      await pumpEventQueue();
      expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
      expectMobilePreview(visible: true);
      await selectCodeTab();
      expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Code');
      expect(web.document.querySelector('.cm-editor'), isNotNull);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));
      expectMobilePreview(visible: false);
    });

    testClient('mobile Output stays selected after desktop collapse and Run switches back from Code', (tester) async {
      await mountApp(tester, width: 600, files: ['lib/main.dart'], split: 60);
      await selectOutputTab();
      await _resizeWindow(1200);
      await click('button[aria-label="Hide preview"]');
      expect(previewSplit().state, const RightCollapsed(0.6));

      await _resizeWindow(600);
      expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Output');
      expectMobilePreview(visible: true);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, 'none');

      await selectCodeTab();
      expect(web.document.querySelector('.cm-editor'), isNotNull);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));
      await click('.main-editor-actions button');
      expect(web.document.querySelector('.small-screen-tab-bar-tab.active')!.textContent, 'Output');
      expectMobilePreview(visible: true);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, 'none');
      final panels = (find.byType(EditorShell).evaluate().single.component as EditorShell).panelController;
      expect(panels.preview, const Split(0.6));
    });

    testClient('bars stay visible without toggle buttons across screen sizes', (tester) async {
      await mountApp(tester, width: 1200, embed: false);
      expect(web.document.querySelector('.app-bar'), isNotNull);
      expect(web.document.querySelector('.app-footer'), isNotNull);
      expect(web.document.querySelector('button[aria-label="Show app bar"]'), isNull);
      expect(web.document.querySelector('button[aria-label="Collapse app bar"]'), isNull);
      expect(web.document.querySelector('button[aria-label="Show status bar"]'), isNull);
      expect(web.document.querySelector('button[aria-label="Collapse status bar"]'), isNull);

      await _resizeWindow(600);
      expect(web.document.querySelector('.app-bar'), isNotNull);
      expect(web.document.querySelector('.app-footer'), isNotNull);
      expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
      await selectOutputTab();
      expectMobilePreview(visible: true);
      await selectCodeTab();
      expectMobilePreview(visible: false);

      await _resizeWindow(1200);
      expect(web.document.querySelector('.app-bar'), isNotNull);
      expect(web.document.querySelector('.app-footer'), isNotNull);
    });

    testClient('retired bar hints leave small-screen navigation usable', (tester) async {
      await mountApp(tester, width: 600, embed: false, panelHints: ['-appbar,-statusbar,-tabs,-tabbar']);
      expect(web.document.querySelector('.app-bar'), isNotNull);
      expect(web.document.querySelector('.app-footer'), isNotNull);
      await selectOutputTab();
      expectMobilePreview(visible: true);
      await selectCodeTab();
      expect(web.document.querySelector('.cm-editor'), isNotNull);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));
    });

    testClient('embed defaults hide bars without reopen controls at every screen size', (tester) async {
      await mountApp(tester, width: 1200);
      expect(web.document.querySelector('#editor-navigation-panel'), isNull);
      expect(web.document.querySelector('.app-bar'), isNull);
      expect(web.document.querySelector('.app-footer'), isNull);
      await _resizeWindow(600);
      expect(web.document.querySelector('#editor-navigation-panel'), isNull);
      expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
      await selectOutputTab();
      expectMobilePreview(visible: true);
    });

    testClient('desktop panel sizes and Console selection survive a narrow layout and back', (tester) async {
      await mountApp(tester, width: 1200);
      fileTreeSplit().split(240);
      previewSplit().split(0.65);
      await pumpEventQueue();
      await click('.bottom-panel [role="tab"]:nth-child(2)');
      bottomSplit().split(0.6);
      await pumpEventQueue();
      await click('button[aria-label="Hide preview"]');
      expect(web.document.querySelector('.preview-container.collapsed'), isNotNull);

      await _resizeWindow(600);
      expect(web.document.querySelector('.small-screen-tab-bar'), isNotNull);
      expectMobilePreview(visible: false);
      expect(fileTreeSplit().state, const LeftHidden(240));
      expect(web.document.querySelector('.small-screen-file-tree-button'), isNotNull);
      expectConsoleSelected();

      await _resizeWindow(1200);
      expect(web.document.querySelector('.small-screen-tab-bar'), isNull);
      expect(web.document.querySelector('.preview-container.collapsed'), isNotNull);
      expect(previewSplit().state, const RightCollapsed(0.65));
      expect(fileTreeSplit().state, const Split(240));
      expectConsoleSelected();

      await click('button[aria-label="Show preview"]');
      final editorShell = web.document.querySelector('.editor-shell')! as web.HTMLElement;
      expect(editorShell.style.flexGrow, '0.65');
    });

    testClient('Code and Output retain collapsed panels, their sizes, and Console selection', (tester) async {
      await mountApp(tester, width: 600);
      fileTreeSplit().split(225);
      await pumpEventQueue();
      await click('button[aria-label="Hide file tree"]');
      await click('.bottom-panel [role="tab"]:nth-child(2)');
      bottomSplit().split(0.6);
      await pumpEventQueue();
      await click('button[aria-label="Hide bottom panel"]');

      await selectOutputTab();
      expectMobilePreview(visible: true);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, 'none');
      expect(web.document.querySelector('.bottom-panel'), isNotNull);

      await selectCodeTab();
      expectMobilePreview(visible: false);
      expect(web.document.querySelector('.cm-editor'), isNotNull);
      expect((web.document.querySelector('.editor-host')! as web.HTMLElement).style.display, isNot('none'));
      expect(byTestIdOrNull(FileTreeTestIds.rail), isNull);
      expect(web.document.querySelector('.small-screen-file-tree-button'), isNotNull);
      expect(fileTreeSplit().state, const LeftHidden(225));
      expect(web.document.querySelector('.bottom-panel.collapsed'), isNotNull);
      expect(web.document.querySelectorAll('.bottom-panel [role="tab"]').length, 2);
      expect(web.document.querySelector('.bottom-panel-content'), isNull);
      expect(bottomSplit().state, const RightCollapsed(0.6));

      // Reopen via the splitter, without changing the selected tab.
      bottomSplit().split();
      await pumpEventQueue();
      expectConsoleSelected();
      await click('button[aria-label="Show file tree"]');
      expect((web.document.querySelector('.file-tree-panel')! as web.HTMLElement).style.flexBasis, '225px');
    });
  });

  for (final (embed, hint) in [(false, '-preview'), (true, '-preview'), (false, '')]) {
    testClient('automatic startup preserves preview layout: embed=$embed, panels=$hint', (tester) async {
      final worker = await DartPadSdk(assetBaseUrl: startupWorkerAssets).dedicatedWorker();
      addTearDown(worker.close);
      final workspace = await worker.createWorkspace();
      final readyWorkspace = Completer<Workspace>();
      var pendingRun = Completer<void>();
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?embed=$embed&sample_id=material.AppBar.1&panels=$hint'),
          loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
              WorkspaceRepository(
                events: events,
                sdk: sdk,
                taskStatus: taskStatus,
                workspaceResourceApi: localApi!,
                workspaceFuture: readyWorkspace.future,
                onFlush: () => pendingRun.future,
              ),
        ),
      );
      await pumpEventQueue();
      if (hint.isEmpty) {
        (web.document.querySelector('button[aria-label="Hide preview"]')! as web.HTMLButtonElement).click();
        await pumpEventQueue();
      }
      final shell = find.byType(EditorShell).evaluate().single.component as EditorShell;
      final panels = shell.panelController;
      final hiddenPreview = panels.preview;
      expect(hiddenPreview, embed ? isA<RightHidden>() : isA<RightCollapsed>());
      readyWorkspace.complete(workspace);
      await pumpEventQueue();
      final container = find.byType(PreviewContainer).evaluate().single.component as PreviewContainer;
      expect(container.preview.state, isA<PreviewStarting>());
      expect(panels.preview, hiddenPreview);

      await container.preview.stopCode();
      pendingRun.complete();
      pendingRun = Completer<void>();
      await pumpEventQueue();
      final run = web.document.querySelector('.main-editor-actions button')! as web.HTMLButtonElement;
      expect(run.disabled, isFalse);
      run.click();
      await pumpEventQueue();
      expect(container.preview.state, isA<PreviewStarting>());
      expect(panels.preview, isA<Split>());
    });
  }

  for (final (source, autoRunInEmbed) in [
    ('', false),
    ('sample=counter', false),
    ('sample=counter&run=true', false),
    ('sample=counter&run=false', false),
    ('sample_id=material.AppBar.0', false),
    ('sample_id=material.AppBar.1&run=true', true),
    ('sample_id=material.AppBar.2', false),
    ('sample_id=material.AppBar.3&run=true', false),
    ('sample_id=material.AppBar.1&run=false', true),
    ('sample_id=material.AppBar.3&run=false', false),
    ('sample_id=material.AppBar.1', true),
    ('sample_id=material.AppBar.1&run=anything', true),
    ('sample_id=material.AppBar.1&run=true&run=false', true),
    ('sample_id=material.AppBar', false),
    ('sample_id=material.ListTile.1', true),
    ('gist=abc&run=true', false),
    ('package=demo&run=true', false),
    ('url=https://example.com/project.tar.gz&run=true', false),
  ]) {
    for (final embed in [false, true]) {
      final autoRun = !embed || autoRunInEmbed;
      testClient('preview autorun=$autoRun with embed=$embed for $source', (tester) async {
        final worker = await DartPadSdk(assetBaseUrl: startupWorkerAssets).dedicatedWorker();
        addTearDown(worker.close);
        final workspace = await worker.createWorkspace();
        // Hold a started Run before it creates a sandbox or compiles code.
        final pendingRun = Completer<void>();
        tester.pumpComponent(
          App(
            projectStore: MemoryProjectStore(),
            initialUri: Uri.parse('/?embed=$embed&$source'),
            loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
            createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
                WorkspaceRepository(
                  events: events,
                  sdk: sdk,
                  taskStatus: taskStatus,
                  workspaceResourceApi: localApi!,
                  workspaceFuture: Future.value(workspace),
                  onFlush: () => pendingRun.future,
                ),
          ),
        );
        await pumpEventQueue();
        expect(web.document.querySelector('.cm-editor'), isNotNull);
        final container = find.byType(PreviewContainer).evaluate().single.component as PreviewContainer;
        expect(container.preview.state, autoRun ? isA<PreviewStarting>() : isA<PreviewInitial>());
        if (!autoRun) {
          (web.document.querySelector('button[aria-label="Hide preview"]')! as web.HTMLButtonElement).click();
          await pumpEventQueue();
          expect(web.document.querySelector('.preview-container.collapsed'), isNotNull);
          final run = web.document.querySelector('.main-editor-actions button')! as web.HTMLButtonElement;
          expect(run.disabled, isFalse);
          run.click();
          await pumpEventQueue();
          expect(container.preview.state, isA<PreviewStarting>());
          expect(web.document.querySelector('.preview-container.collapsed'), isNull);
        }
      });

      testClient('worker startup=$autoRun with embed=$embed for $source', (tester) async {
        final starts = <Completer<DartPad>>[];
        tester.pumpComponent(
          App(
            projectStore: MemoryProjectStore(),
            initialUri: Uri.parse('/?embed=$embed&$source'),
            loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
            createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
              expect(deferWorker, embed);
              return WorkspaceRepository.create(
                events: events,
                sdk: sdk,
                taskStatus: taskStatus,
                localApi: localApi,
                deferWorker: deferWorker,
                createWorker: () {
                  final start = Completer<DartPad>();
                  starts.add(start);
                  return start.future;
                },
              );
            },
          ),
        );
        await pumpEventQueue();
        expect(web.document.querySelector('.cm-editor'), isNotNull);
        expect(starts, hasLength(autoRun ? 1 : 0));
        if (!autoRun) {
          expect(web.document.querySelector('.preview iframe'), isNull);
          final run = web.document.querySelector('.main-editor-actions button')! as web.HTMLButtonElement;
          expect(run.disabled, isFalse);
          run.click();
          await pumpEventQueue();
          expect(starts, hasLength(1));
        }
      });
    }
  }

  for (final (device, userAgent) in [
    ('iPhone', 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) Mobile/15E148 Safari/604.1'),
    ('iPad', 'Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Safari/604.1'),
    ('Android', 'Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/130.0 Mobile Safari/537.36'),
  ]) {
    for (final embed in [false, true]) {
      testClient('mobile docs sample startup on $device with embed=$embed', (tester) async {
        setUserAgent(userAgent);
        final starts = <Completer<DartPad>>[];
        tester.pumpComponent(
          App(
            projectStore: MemoryProjectStore(),
            initialUri: Uri.parse('/?embed=$embed&sample_id=material.AppBar.1&run=true'),
            loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
            createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
                WorkspaceRepository.create(
                  events: events,
                  sdk: sdk,
                  taskStatus: taskStatus,
                  localApi: localApi,
                  deferWorker: deferWorker,
                  createWorker: () {
                    final start = Completer<DartPad>();
                    starts.add(start);
                    return start.future;
                  },
                ),
          ),
        );
        await pumpEventQueue();
        expect(web.document.querySelector('.cm-editor'), isNotNull);
        expect(starts, hasLength(embed ? 0 : 1));
        final container = find.byType(PreviewContainer).evaluate().single.component as PreviewContainer;
        expect(container.preview.state, isA<PreviewInitial>());
        expect(web.document.querySelector('.preview iframe'), isNull);
        if (embed) {
          final run = web.document.querySelector('.main-editor-actions button')! as web.HTMLButtonElement;
          expect(run.disabled, isFalse);
          run.click();
          await pumpEventQueue();
          expect(starts, hasLength(1));
          expect(container.preview.state, isA<PreviewStarting>());
        }
      });
    }
  }

  for (final run in ['', '&run=false', '&run=true', '&run=anything', '&run=true&run=false']) {
    testClient('embed handshake injects without starting: $run', (tester) async {
      late WorkspaceRepository repository;
      final starts = <Completer<DartPad>>[];
      final originalName = web.window.name;
      web.window.name = 'flutter-docs-example';
      addTearDown(() => web.window.name = originalName);
      final readyMessages = <Object?>[];
      final subscription = web.EventStreamProviders.messageEvent.forTarget(web.window.parent).listen((event) {
        final data = event.data;
        if (data == null || !data.isA<JSObject>()) {
          return;
        }
        final message = data as JSObject;
        final type = message.getProperty<JSAny?>('type'.toJS)?.dartify();
        final sender = message.getProperty<JSAny?>('sender'.toJS)?.dartify();
        if (type == 'ready' && sender == web.window.name) {
          readyMessages.add({'type': type, 'sender': sender});
          injectSource("void main() { print('injected'); }");
        }
      });
      addTearDown(subscription.cancel);
      tester.pumpComponent(
        App(
          initialUri: Uri.parse('?embed=true&file=README.md$run'),
          loadSource: (_) async => contents({
            'README.md': '# Keep me',
            'lib/main.dart': "import 'package:flutter/widgets.dart';\nvoid main() => runApp(const SizedBox());",
            'pubspec.yaml': 'name: example\ndependencies:\n  flutter:\n    sdk: flutter\n',
          }),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            return repository = WorkspaceRepository.create(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              localApi: localApi,
              deferWorker: deferWorker,
              createWorker: () {
                final start = Completer<DartPad>();
                starts.add(start);
                return start.future;
              },
            );
          },
        ),
      );
      await pumpEventQueue();
      expect(readyMessages, [
        {'sender': 'flutter-docs-example', 'type': 'ready'},
      ]);
      expect(
        web.document.querySelector('.editor-tab-slot.active .cm-content')!.textContent,
        contains("print('injected')"),
      );
      expect(await repository.workspaceResourceApi.readFileAsText('lib/main.dart'), contains("print('injected')"));
      expect(await repository.workspaceResourceApi.readFileAsText('README.md'), '# Keep me');
      expect(repository.sdk.isFlutter, isTrue);
      final preview = (find.byType(PreviewContainer).evaluate().single.component as PreviewContainer).preview;
      expect(preview.previewMode, RunMode.console);
      expect(starts, isEmpty);

      injectSource("void main() { print('updated'); }");
      await pumpEventQueue();
      expect(
        web.document.querySelector('.editor-tab-slot.active .cm-content')!.textContent,
        contains("print('updated')"),
      );
      expect(await repository.workspaceResourceApi.readFileAsText('lib/main.dart'), contains("print('updated')"));
      expect(starts, isEmpty);
      expect(repository.hasRuntime, isFalse);
      expect(web.document.querySelector('.app-footer'), isNull);
      expect(web.document.querySelector('.preview iframe'), isNull);
    });
  }

  testClient('early embed messages survive asynchronous project loading', (tester) async {
    final download = Completer<Project>();
    tester.pumpComponent(
      App(
        initialUri: Uri.parse('?embed=true'),
        loadSource: (_) => download.future,
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
            WorkspaceRepository.create(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              localApi: localApi,
              deferWorker: deferWorker,
              createWorker: () => Completer<DartPad>().future,
            ),
      ),
    );
    injectSource("void main() { print('early'); }");
    download.complete(contents({'lib/main.dart': 'void main() {}'}));
    await pumpEventQueue();
    expect(web.document.querySelector('.cm-content')!.textContent, contains("print('early')"));
  });

  testClient('seven protocol embeds stay idle and coordinate after manual activation', (tester) async {
    final repositories = List<WorkspaceRepository?>.filled(7, null);
    final starts = List<int>.filled(7, 0);
    tester.pumpComponent(
      div([
        for (var i = 0; i < 7; i++)
          div(classes: 'protocol-$i', [
            App(
              initialUri: Uri.parse('?run=true&embed=true'),
              loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
              createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
                expect(deferWorker, isTrue);
                return repositories[i] = WorkspaceRepository.create(
                  events: events,
                  sdk: sdk,
                  taskStatus: taskStatus,
                  localApi: localApi,
                  deferWorker: deferWorker,
                  createWorker: () {
                    starts[i]++;
                    return Completer<DartPad>().future;
                  },
                );
              },
            ),
          ]),
      ]),
    );
    await pumpEventQueue();
    expect(web.document.querySelectorAll('.cm-editor').length, 7);
    expect(starts, everyElement(0));
    injectSource("void main() { print('injected'); }");
    await pumpEventQueue();
    for (final repository in repositories) {
      expect(await repository!.workspaceResourceApi.readFileAsText('lib/main.dart'), contains("print('injected')"));
      expect(repository.hasRuntime, isFalse);
    }
    expect(starts, everyElement(0));
    expect(web.document.querySelector('.preview iframe'), isNull);

    Future<void> notifyStorage() async {
      // These app instances share a test window. Real sibling iframes receive
      // this notification from the browser when another frame writes storage.
      web.window.dispatchEvent(
        web.StorageEvent('storage', web.StorageEventInit(storageArea: web.window.localStorage)),
      );
      await pumpEventQueue();
    }

    for (var i = 0; i < 3; i++) {
      (web.document.querySelector('.protocol-$i .main-editor-actions button')! as web.HTMLButtonElement).click();
      await pumpEventQueue();
      await notifyStorage();
    }
    expect(starts, [1, 1, 1, 0, 0, 0, 0]);
    expect(repositories.map((repository) => repository!.hasRuntime), [false, true, true, false, false, false, false]);
    expect(web.document.querySelector('.protocol-0 button[aria-label="Resume"]'), isNotNull);

    injectSource("void main() { print('updated while paused'); }");
    await pumpEventQueue();
    expect(starts, [1, 1, 1, 0, 0, 0, 0]);
    expect(repositories.first!.hasRuntime, isFalse);
    expect(web.document.querySelector('.protocol-0 button[aria-label="Resume"]'), isNotNull);
    expect(
      await repositories.first!.workspaceResourceApi.readFileAsText('lib/main.dart'),
      contains('updated while paused'),
    );

    (web.document.querySelector('.protocol-0 button[aria-label="Resume"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();
    await notifyStorage();
    expect(starts, [2, 1, 1, 0, 0, 0, 0]);
    expect(repositories.map((repository) => repository!.hasRuntime), [true, false, true, false, false, false, false]);
  });

  for (final query in ['', '?embed=false']) {
    testClient('without embed mode, protocol accepts code while the worker is starting: $query', (tester) async {
      final readyMessages = <Object?>[];
      final subscription = web.EventStreamProviders.messageEvent.forTarget(web.window.parent).listen((event) {
        final data = event.data;
        if (data == null || !data.isA<JSObject>()) {
          return;
        }
        final message = data as JSObject;
        final type = message.getProperty<JSAny?>('type'.toJS)?.dartify();
        final sender = message.getProperty<JSAny?>('sender'.toJS)?.dartify();
        if (type == 'ready' && sender == web.window.name) {
          readyMessages.add({'type': type, 'sender': sender});
          injectSource("void main() { print('injected'); }");
        }
      });
      addTearDown(subscription.cancel);
      late WorkspaceRepository repository;
      var starts = 0;
      tester.pumpComponent(
        App(
          initialUri: Uri.parse(query),
          projectStore: MemoryProjectStore(),
          loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            expect(deferWorker, isFalse);
            return repository = WorkspaceRepository.create(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              localApi: localApi,
              deferWorker: deferWorker,
              createWorker: () {
                starts++;
                return Completer<DartPad>().future;
              },
            );
          },
        ),
      );
      await pumpEventQueue();
      expect(readyMessages, hasLength(1));
      expect(await repository.workspaceResourceApi.readFileAsText('lib/main.dart'), contains("print('injected')"));
      expect(web.document.querySelector('.cm-content')!.textContent, contains("print('injected')"));

      injectSource("void main() { print('updated'); }");
      await pumpEventQueue();
      expect(readyMessages, hasLength(1));
      expect(starts, 1);
      expect(await repository.workspaceResourceApi.readFileAsText('lib/main.dart'), contains("print('updated')"));
      expect(web.document.querySelector('.cm-content')!.textContent, contains("print('updated')"));
      expect(web.document.querySelector('.app-footer'), isNotNull);
    });
  }

  testClient('embed Run lazily starts the runtime and can resume while retired startup is pending', (tester) async {
    late WorkspaceRepository repository;
    final starts = <Completer<DartPad>>[];
    tester.pumpComponent(
      App(
        initialUri: Uri.parse('/?sample_id=material.ListTile.3&run=false&embed=true'),
        loadSource: (_) async => contents({'lib/main.dart': 'void main() {}'}),
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
          expect(deferWorker, isTrue);
          return repository = WorkspaceRepository.create(
            events: events,
            sdk: sdk,
            taskStatus: taskStatus,
            localApi: localApi,
            deferWorker: deferWorker,
            createWorker: () {
              final start = Completer<DartPad>();
              starts.add(start);
              return start.future;
            },
          );
        },
      ),
    );
    await pumpEventQueue();
    expect(starts, isEmpty);
    final editor = web.document.querySelector('.cm-editor');
    expect(editor, isNotNull);
    final run = web.document.querySelector('.main-editor-actions button')! as web.HTMLButtonElement;
    run.click();
    await pumpEventQueue();
    expect(starts, hasLength(1));
    expect(repository.hasRuntime, isTrue);
    expect(web.document.querySelector('.cm-editor'), equals(editor));
    expect(run.disabled, isTrue);
    final firstKey = '${EmbedRuntimeController.storageKeyPrefix}other-a';
    final secondKey = '${EmbedRuntimeController.storageKeyPrefix}other-b';
    final timestamp = DateTime.now().millisecondsSinceEpoch + 100;
    web.window.localStorage.setItem(firstKey, jsonEncode({'lastSeen': timestamp}));
    web.window.localStorage.setItem(secondKey, jsonEncode({'lastSeen': timestamp + 1}));
    addTearDown(() {
      web.window.localStorage.removeItem(firstKey);
      web.window.localStorage.removeItem(secondKey);
    });
    web.window.dispatchEvent(
      web.StorageEvent(
        'storage',
        web.StorageEventInit(
          key: secondKey,
          storageArea: web.window.localStorage,
        ),
      ),
    );
    await pumpEventQueue();
    expect(repository.hasRuntime, isFalse);
    expect(web.document.querySelector('.cm-editor'), equals(editor));
    expect(run.disabled, isFalse);
    expect(web.document.body!.textContent, contains('LSP and Preview paused'));
    final resume = web.document.querySelector('button[aria-label="Resume"]')! as web.HTMLButtonElement;
    expect(resume.disabled, isFalse);
    resume.click();
    await pumpEventQueue();
    expect(starts, hasLength(2));
    expect(web.document.querySelector('button[aria-label="Resume"]'), isNull);
    starts.first.completeError(StateError('Retired startup failed'));
    await pumpEventQueue();
    expect(repository.hasRuntime, isTrue);
    expect(web.document.body!.textContent, isNot(contains('Retired startup failed')));
    expect(run.disabled, isTrue);
  });

  for (final source in ['sample=counter', 'sample_id=material.AppBar.1&channel=stable']) {
    for (final split in [5, 60, 95]) {
      testClient('embed layout and split=$split are source-independent for $source', (tester) async {
        tester.pumpComponent(
          App(
            projectStore: MemoryProjectStore(),
            initialUri: Uri.parse('/?$source&split=$split&embed=true'),
            loadSource: (_) async => contents({
              'lib/main.dart': "import 'package:flutter/material.dart'; void main() {}",
              'pubspec.yaml': 'name: demo\ndependencies:\n  flutter:\n    sdk: flutter\n',
            }),
            createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
              expect(sdk.isFlutter, isTrue);
              expect(deferWorker, isTrue);
              return WorkspaceRepository(
                events: events,
                taskStatus: taskStatus,
                sdk: sdk,
                workspaceResourceApi: localApi!,
                // Keep automatic startup pending while checking the layout.
                workspaceFuture: Completer<Workspace>().future,
              );
            },
          ),
        );
        await pumpEventQueue();

        expect(web.document.querySelector('.app-bar'), isNull);
        expect(web.document.querySelector('.app-footer'), isNull);
        expect(byTestIdOrNull(FileTreeTestIds.rail), isNull);
        expect(web.document.querySelector('.editor-tab-bar'), isNull);
        expect(web.document.querySelector('.editor-breadcrumbs'), isNull);
        final editorShell = web.document.querySelector('.editor-shell')! as web.HTMLElement;
        expect(editorShell.style.flexGrow, (split / 100).toString());
      });
    }
  }

  for (final embed in [false, true]) {
    testClient('a URL without a source opens the remembered sample, embed=$embed', (tester) async {
      web.window.localStorage.setItem('dartpad:sample', 'fibonacci');
      final sources = <ProjectSource>[];
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?embed=$embed'),
          loadSource: (source) async {
            sources.add(source);
            return contents({'bin/main.dart': 'void main() {}'});
          },
        ),
      );
      await pumpEventQueue();
      expect((sources.single as SampleProjectSource).sampleId, embed ? null : 'fibonacci');
      expect(web.window.localStorage.getItem('dartpad:sample'), 'fibonacci');
    });

    testClient('a loaded sample is remembered outside embeds, embed=$embed', (tester) async {
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?sample=dart&embed=$embed'),
          loadSource: (_) async => contents({'bin/main.dart': 'void main() {}'}),
        ),
      );
      await pumpEventQueue();
      expect(web.window.localStorage.getItem('dartpad:sample'), embed ? null : 'dart');
    });
  }

  for (final sampleId in ['', 'removed-sample']) {
    testClient('an unavailable remembered sample is cleared and the default is loaded: "$sampleId"', (tester) async {
      web.window.localStorage.setItem('dartpad:sample', sampleId);
      final sources = <ProjectSource>[];
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse(''),
          loadSource: (source) async {
            sources.add(source);
            return contents({'lib/main.dart': 'void main() {}'});
          },
        ),
      );
      await pumpEventQueue();
      expect((sources.single as SampleProjectSource).sampleId, isNull);
      expect(web.window.localStorage.getItem('dartpad:sample'), isNull);
      expect(web.document.querySelector('[role="alertdialog"]'), isNull);
    });
  }

  testClient('a file-only link loads the default instead of the remembered sample', (tester) async {
    web.window.localStorage.setItem('dartpad:sample', 'dart');
    final sources = <ProjectSource>[];
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?file=lib%2Fmain.dart&s=19'),
        loadSource: (source) async {
          sources.add(source);
          final isDart = (source as SampleProjectSource).sampleId == 'dart';
          return contents({'${isDart ? 'bin' : 'lib'}/main.dart': 'void main() {}'});
        },
      ),
    );
    await pumpEventQueue();
    expect((sources.single as SampleProjectSource).sampleId, isNull);
    expect(web.document.querySelector('[role="alertdialog"]'), isNull);
    expect(web.window.localStorage.getItem('dartpad:sample'), 'dart');
  });

  testClient('a sample that fails to load is not remembered', (tester) async {
    web.window.localStorage.setItem('dartpad:sample', 'dart');
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?sample=removed-sample'),
        loadSource: (source) => source.loadProject(),
      ),
    );
    await pumpEventQueue();
    expect(web.document.querySelector('[role="alertdialog"]'), isNotNull);
    expect(web.window.localStorage.getItem('dartpad:sample'), 'dart');
  });

  testClient('a sample with an invalid project configuration is not remembered', (tester) async {
    web.window.localStorage.setItem('dartpad:sample', 'counter');
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?sample=dart&file=missing.dart'),
        loadSource: (_) async => contents({'bin/main.dart': 'void main() {}'}),
      ),
    );
    await pumpEventQueue();
    expect(web.document.querySelector('[role="alertdialog"]')?.textContent, contains('Project file not found'));
    expect(web.window.localStorage.getItem('dartpad:sample'), 'counter');
  });

  for (final hasMain in [true, false]) {
    testClient('missing README opens main when available, hasMain=$hasMain', (tester) async {
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?sample=counter'),
          loadSource: (_) async => contents({if (hasMain) 'lib/main.dart': 'void main() {}'}),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
              WorkspaceRepository(
                events: events,
                sdk: sdk,
                taskStatus: taskStatus,
                workspaceResourceApi: localApi!,
                workspaceFuture: Completer<Workspace>().future,
              ),
        ),
      );
      await pumpEventQueue();
      if (hasMain) {
        expect(web.document.querySelectorAll('.editor-tab').length, 1);
        expect(web.document.querySelector('.editor-tab.active .editor-tab-name')?.textContent, 'main.dart');
      } else {
        expect(web.document.querySelector('.editor-tab'), isNull);
      }
    });
  }

  for (final embed in [false, true]) {
    testClient('project load failures show an error dialog with recovery, embed=$embed', (tester) async {
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?sample=counter&embed=$embed'),
          loadSource: (_) async => throw const FormatException('Project download failed'),
        ),
      );
      await pumpEventQueue();
      expect(web.document.querySelector('[role="alertdialog"]')?.textContent, contains('Project download failed'));
      expect(web.document.querySelector('button[aria-label="Reload Page"]'), isNotNull);
      if (embed) {
        expect(web.document.querySelector('.app-bar'), isNull);
      }
      expect(web.document.querySelector('.editor-tab'), isNull);
    });

    testClient('the error dialog opens a fresh default sample, embed=$embed', (tester) async {
      final previous = savedProject(query: '', text: 'previous work', sessionId: 1);
      final store = MemoryProjectStore(previous);
      final sources = <ProjectSource>[];
      final repositories = <WorkspaceRepository>[];
      web.window.localStorage.setItem('dartpad:sample', 'dart');
      tester.pumpComponent(
        App(
          projectStore: store,
          initialUri: Uri.parse('?file=missing.dart&s=19&embed=$embed'),
          loadSource: (source) async {
            sources.add(source);
            return contents({'lib/main.dart': 'void main() { print("default"); }'});
          },
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            final repository = WorkspaceRepository(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              workspaceResourceApi: localApi!,
              workspaceFuture: Completer<Workspace>().future,
            );
            repositories.add(repository);
            return repository;
          },
        ),
      );
      await pumpEventQueue();
      expect(web.document.querySelector('[role="alertdialog"]')?.textContent, contains('Project file not found'));
      (web.document.querySelector('button[aria-label="Open default sample"]')! as web.HTMLButtonElement).click();
      await pumpEventQueue();
      expect((sources.last as SampleProjectSource).sampleId, 'counter');
      expect(web.document.querySelector('[role="alertdialog"]'), isNull);
      expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), contains('default'));
      final query = Uri.base.queryParameters;
      expect(query['sample'], 'counter');
      expect(query['file'], isNull);
      expect(query['embed'], embed ? 'true' : isNull);
      expect(store.entries['saved']!.state, same(previous));
    });
  }

  for (final (error, message) in [
    (
      const PubPackageMetadataException('pub.dev returned invalid JSON for demo version 1.2.3.'),
      'Could not load package metadata: pub.dev returned invalid JSON for demo version 1.2.3.',
    ),
    (
      const PackageVersionNotFoundException('demo version 1.2.3'),
      'Package version not found: demo version 1.2.3.',
    ),
  ]) {
    testClient('project source failures show their message in the error dialog: ${error.runtimeType}', (tester) async {
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?package=demo&version=1.2.3'),
          loadSource: (_) async => throw error,
        ),
      );
      await pumpEventQueue();
      expect(
        web.document.querySelector('[role="alertdialog"]')?.textContent,
        contains(message),
      );
    });
  }

  for (final channel in ['beta', 'main']) {
    testClient('switching to Flutter $channel replaces the worker and preserves files and tabs', (tester) async {
      final repositories = <WorkspaceRepository>[];
      final workers = [await TestWorker.start(), await TestWorker.start()];
      for (final worker in workers) {
        addTearDown(worker.dispose);
      }
      var loads = 0;
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?sdk=flutter&run=false&file=README.md&file=lib/main.dart'),
          loadSource: (_) async {
            loads++;
            return contents({'README.md': '# Project', 'lib/main.dart': 'void main() {}'});
          },
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            final repository = WorkspaceRepository(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              workspaceResourceApi: localApi!,
              dartpad: workers[repositories.length].dartpad,
              workspaceFuture: Completer<Workspace>().future,
              readyWorkspaceFuture: Future.error(StateError('Test worker unavailable')),
            );
            repositories.add(repository);
            return repository;
          },
        ),
      );
      await pumpEventQueue();
      final old = repositories.single;
      final oldShell = find.byType(EditorShell).evaluate().single.component as EditorShell;
      final mainTab = oldShell.openTabs!.singleWhere((tab) => tab.path == 'lib/main.dart') as WorkspaceCodeMirrorTab;
      const editedSource = 'void main() { print("keep edits"); }';
      mainTab.editor.text = editedSource;

      await _selectFlutterChannel(channel);

      expect(loads, 1);
      expect(repositories, hasLength(2));
      final next = repositories.last;
      expect(next.sdk, availableSdks.singleWhere((sdk) => sdk.isFlutter && sdk.channel == channel));
      expect(next.dartpad, isNot(same(old.dartpad)));
      expect(old.isClosed, isTrue);
      expect(workers.first.isClosed, isTrue);
      expect(await next.workspaceResourceApi.readFileAsText('lib/main.dart'), editedSource);
      final newShell = find.byType(EditorShell).evaluate().single.component as EditorShell;
      expect(newShell.openTabs!.map((tab) => tab.path), ['README.md', 'lib/main.dart']);
      expect(newShell.activeFile, 'README.md');

      tester.binding.detachRootComponent();
      await pumpEventQueue();
      expect(next.isClosed, isTrue);
      expect(workers.last.isClosed, isTrue);
    });
  }

  for (final channel in ['stable', 'beta', 'main']) {
    testClient('opening examples keeps $channel across Dart and Flutter projects', (tester) async {
      final repositories = <WorkspaceRepository>[];
      final workers = [for (var i = 0; i < 5; i++) await TestWorker.start()];
      for (final worker in workers) {
        addTearDown(worker.dispose);
      }
      final loadedSamples = <String>[];
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?sample=counter'),
          loadSource: (source) async {
            final sample = (source as SampleProjectSource).sampleId!;
            loadedSamples.add(sample);
            final isFlutter = sample != 'dart';
            return contents({
              'pubspec.yaml': 'name: demo\n${isFlutter ? 'dependencies:\n  flutter:\n    sdk: flutter\n' : ''}',
              '${isFlutter ? 'lib' : 'bin'}/main.dart': 'void main() { print("$sample"); }',
            });
          },
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            final repository = WorkspaceRepository(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              workspaceResourceApi: localApi!,
              dartpad: workers[repositories.length].dartpad,
              workspaceFuture: Completer<Workspace>().future,
              readyWorkspaceFuture: Future.error(StateError('Test worker unavailable')),
            );
            repositories.add(repository);
            return repository;
          },
        ),
      );
      await pumpEventQueue();
      if (channel != 'stable') {
        await _selectFlutterChannel(channel);
      }
      expect(repositories.last.sdk.channel, channel);
      expect(loadedSamples, ['counter']);

      for (final (sample, name, isFlutter) in [
        ('sunflower', 'Sunflower', true),
        ('dart', 'Dart Snippet', false),
        ('flutter', 'Flutter Snippet', true),
      ]) {
        final previous = repositories.last;
        final previousCount = repositories.length;
        (web.document.querySelector('button[aria-label="New"]')! as web.HTMLButtonElement).click();
        await pumpEventQueue();
        final items = web.document.querySelectorAll('.dropdown-menu-item');
        final item = [
          for (var i = 0; i < items.length; i++) items.item(i)!,
        ].singleWhere((item) => item.textContent!.trim() == name);
        (item as web.HTMLButtonElement).click();
        await pumpEventQueue();

        expect(repositories, hasLength(previousCount + 1));
        final next = repositories.last;
        expect(
          next.sdk,
          availableSdks.singleWhere((sdk) => sdk.isFlutter == isFlutter && sdk.channel == channel),
        );
        expect(next.dartpad, isNot(same(previous.dartpad)));
        expect(previous.isClosed, isTrue);
        expect(workers[previousCount - 1].isClosed, isTrue);
        expect(loadedSamples.last, sample);
        expect(web.document.querySelector('.cm-content')!.textContent, contains('print("$sample")'));
        expect(Uri.parse(web.window.location.href).queryParameters['sample'], sample);
        expect(web.window.localStorage.getItem('dartpad:sample'), sample);
      }
      expect(loadedSamples, ['counter', 'sunflower', 'dart', 'flutter']);

      tester.binding.detachRootComponent();
      await pumpEventQueue();
      expect(repositories.last.isClosed, isTrue);
      expect(workers[repositories.length - 1].isClosed, isTrue);
    });
  }

  for (final initialSample in ['fibonacci', 'dart']) {
    testClient('opening Dart Snippet from $initialSample creates a fresh same-SDK worker', (tester) async {
      final originalUrl = web.window.location.href;
      addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
      final repositories = <WorkspaceRepository>[];
      final workers = [await TestWorker.start(), await TestWorker.start()];
      for (final worker in workers) {
        addTearDown(worker.dispose);
      }
      var loads = 0;
      tester.pumpComponent(
        App(
          projectStore: MemoryProjectStore(),
          initialUri: Uri.parse('?sample=$initialSample'),
          loadSource: (_) async => contents({'lib/main.dart': 'void main() { print(${++loads}); }'}),
          createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
            final repository = WorkspaceRepository(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              workspaceResourceApi: localApi!,
              dartpad: workers[repositories.length].dartpad,
              workspaceFuture: Completer<Workspace>().future,
              readyWorkspaceFuture: Future.error(StateError('Test worker unavailable')),
            );
            repositories.add(repository);
            return repository;
          },
        ),
      );
      await pumpEventQueue();
      final old = repositories.single;
      expect(old.isClosed, isFalse);
      expect(workers.first.isClosed, isFalse);
      (web.document.querySelector('button[aria-label="New"]')! as web.HTMLElement).click();
      await pumpEventQueue();
      final items = web.document.querySelectorAll('.dropdown-menu-item');
      final snippet = [
        for (var i = 0; i < items.length; i++) items.item(i)!,
      ].singleWhere((item) => item.textContent!.contains('Dart Snippet'));
      (snippet as web.HTMLElement).click();
      await pumpEventQueue();

      expect(loads, 2);
      expect(repositories, hasLength(2));
      final next = repositories.last;
      expect(next.sdk, old.sdk);
      expect(next.dartpad, isNot(same(old.dartpad)));
      expect(old.isClosed, isTrue);
      expect(workers.first.isClosed, isTrue);
      expect(next.isClosed, isFalse);
      expect(workers.last.isClosed, isFalse);
      expect(web.document.querySelector('.cm-content')!.textContent, contains('print(2)'));

      tester.binding.detachRootComponent();
      await pumpEventQueue();
      expect(next.isClosed, isTrue);
      expect(workers.last.isClosed, isTrue);
    });
  }

  testClient('failed sample reset removes and disposes the old session', (tester) async {
    final originalUrl = web.window.location.href;
    addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
    late WorkspaceRepository old;
    final worker = await TestWorker.start();
    addTearDown(worker.dispose);
    var loads = 0;
    tester.pumpComponent(
      App(
        projectStore: MemoryProjectStore(),
        initialUri: Uri.parse('?file=README.md'),
        loadSource: (_) async {
          if (++loads > 1) {
            throw const FormatException('New sample failed');
          }
          return contents({'README.md': '# Original project'});
        },
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) =>
            old = WorkspaceRepository(
              events: events,
              sdk: sdk,
              taskStatus: taskStatus,
              workspaceResourceApi: localApi!,
              dartpad: worker.dartpad,
              workspaceFuture: Completer<Workspace>().future,
              readyWorkspaceFuture: Future.error(StateError('Test worker unavailable')),
            ),
      ),
    );
    await pumpEventQueue();
    expect(web.document.querySelector('.editor-tab'), isNotNull);
    (web.document.querySelector('button[aria-label="New"]')! as web.HTMLElement).click();
    await pumpEventQueue();
    (web.document.querySelector('.dropdown-menu-item')! as web.HTMLElement).click();
    await pumpEventQueue();
    expect(loads, 2);
    expect(web.window.location.search, contains('sample='));
    expect(web.document.querySelector('.editor-tab'), isNull);
    expect(web.document.querySelector('[role="alertdialog"]')?.textContent, contains('New sample failed'));
    expect(old.isClosed, isTrue);
    expect(worker.isClosed, isTrue);
    expect(() => old.taskStatus.startTask(TaskKind.loadingCode), throwsStateError);
  });
}

void injectSource(String source) {
  web.window.dispatchEvent(
    web.MessageEvent(
      'message',
      web.MessageEventInit(
        source: web.window.parent,
        origin: 'https://docs.flutter.dev',
        data: {'type': 'sourceCode', 'sourceCode': source}.jsify(),
      ),
    ),
  );
}

// Opens the footer SDK selector and picks the Flutter SDK of [channel]. Beta and main share
// a version label, so the channel tag identifies the entry.
Future<void> _selectFlutterChannel(String channel) async {
  (web.document.querySelector('.app-footer-sdk-trigger')! as web.HTMLButtonElement).click();
  await pumpEventQueue();
  final label = availableSdks.singleWhere((sdk) => sdk.isFlutter && sdk.channel == channel).menuLabel;
  final items = web.document.querySelectorAll('.dropdown-menu-item');
  final item =
      [
        for (var i = 0; i < items.length; i++) items.item(i)! as web.Element,
      ].singleWhere(
        (item) =>
            item.querySelector('.dropdown-menu-item-name')?.textContent == label &&
            item.querySelector('.sdk-tag')?.textContent == channel,
      );
  (item as web.HTMLButtonElement).click();
  await pumpEventQueue();
}

// Headless Chrome cannot reliably resize the test iframe's native viewport.
// Override the browser input used by App and send its normal resize event.
Future<void> _resizeWindow(int width) async {
  _defineProperty(web.window, 'innerWidth'.toJS, {'configurable': true, 'value': width}.jsify() as JSObject);
  web.window.dispatchEvent(web.Event('resize'));
  await pumpEventQueue();
}

@JS('Object.defineProperty')
external void _defineProperty(JSObject target, JSString property, JSObject descriptor);

@JS('Object.getOwnPropertyDescriptor')
external JSObject? _getOwnPropertyDescriptor(JSObject target, JSString property);
