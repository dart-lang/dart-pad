// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:codemirror_dart/codemirror_dart.dart';
import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/features/bottom_panel/view_models/diagnostics_view_model.dart';
import 'package:dartpad_frontend/features/editor/codemirror/code_mirror_tab.dart';
import 'package:dartpad_frontend/features/editor/codemirror/code_mirror_tab_adapter.dart';
import 'package:dartpad_frontend/features/editor/codemirror/codemirror_styles.dart';
import 'package:dartpad_frontend/features/editor/components/code_action_panel.dart';
import 'package:dartpad_frontend/features/editor/components/editor_shell.dart';
import 'package:dartpad_frontend/features/editor/components/editor_stack.dart';
import 'package:dartpad_frontend/features/editor/components/editor_tab_bar.dart';
import 'package:dartpad_frontend/features/editor/components/markdown_view_switch.dart';
import 'package:dartpad_frontend/features/editor/editor_link_handler.dart';
import 'package:dartpad_frontend/features/editor/image/image_tab.dart';
import 'package:dartpad_frontend/features/editor/view_models/tabs_view_model.dart';
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/panel_layout_controller.dart';
import 'package:dartpad_frontend/features/shared/workspace_mode.dart';
import 'package:jaspr/dom.dart' as dom;
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

/// An in-memory workspace resource API used by editor view-model tests.
final class FakeWorkspaceController implements WorkspaceResourceApi {
  final Map<String, String> files = {
    'lib/main.dart': 'void main() {}',
    'pubspec.yaml': 'name: test',
  };
  final Map<String, Uint8List> binaryFiles = {};
  Error? readError;
  Error? writeError;
  final changes = StreamController<WorkspaceChangeEvent>.broadcast();

  @override
  Stream<WorkspaceChangeEvent> get changeEvents => changes.stream;

  void moveFile(String oldPath, String newPath) {
    if (files.containsKey(oldPath)) {
      files[newPath] = files.remove(oldPath)!;
    } else {
      binaryFiles[newPath] = binaryFiles.remove(oldPath)!;
    }
    changes.add(WorkspaceChangeEvent(type: WorkspaceChangeEventType.move, path: newPath, oldPath: oldPath));
  }

  void moveFolder(String oldPath, String newPath) {
    final descendants = files.entries.where((entry) => isWithinWorkspaceFolder(entry.key, oldPath)).toList();
    for (final entry in descendants) {
      files.remove(entry.key);
      files[rebaseWorkspacePath(entry.key, oldPath, newPath)] = entry.value;
    }
    final binaryDescendants = binaryFiles.entries
        .where((entry) => isWithinWorkspaceFolder(entry.key, oldPath))
        .toList();
    for (final entry in binaryDescendants) {
      binaryFiles.remove(entry.key);
      binaryFiles[rebaseWorkspacePath(entry.key, oldPath, newPath)] = entry.value;
    }
    changes.add(WorkspaceChangeEvent(type: WorkspaceChangeEventType.move, path: newPath, oldPath: oldPath));
  }

  @override
  Future<void> get changeEventsReady => Future.value();

  @override
  Future<bool> fileExist(String path) async => files.containsKey(path) || binaryFiles.containsKey(path);

  @override
  Future<bool> folderExist(String path) async => false;

  @override
  Future<String> readFileAsText(String path) async {
    if (readError case final error?) {
      throw error;
    }
    return files[path]!;
  }

  @override
  Future<void> writeFileFromText(String path, String content) async {
    if (writeError case final error?) {
      throw error;
    }
    files[path] = content;
  }

  @override
  Future<Uint8List> readFileAsBytes(String path) async =>
      binaryFiles[path] ?? Uint8List.fromList(files[path]!.codeUnits);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Runs the [TabsViewModel] test suite.
void main() {
  late FakeWorkspaceController workspace;
  final systemFiles = <Uri, String>{};
  Completer<void>? systemReadGate;
  var runCount = 0;
  TabsViewModel? tabs;
  DiagnosticsViewModel? diagnostics;

  setUpAll(() async {
    final script = web.document.createElement('script') as web.HTMLScriptElement;
    final loaded = web.EventStreamProviders.loadEvent.forTarget(script).first;
    script.src = 'packages/codemirror_dart/assets/codemirror-dart.bundle.min.js';
    web.document.head!.appendChild(script);
    await loaded;
  });

  setUp(() async {
    workspace = FakeWorkspaceController();
    systemFiles.clear();
    systemReadGate = null;
    runCount = 0;
    tabs = TabsViewModel(
      workspaceResourceApi: workspace,
      adapters: [
        CodeMirrorTabAdapter(
          projectRoot: '',
          onOpenLink: (sourcePath, href, preventDefault) => openEditorLink(
            sourcePath,
            href,
            projectRoot: '',
            tabs: tabs!,
            preventDefault: preventDefault,
          ),
          readSystemFile: (uri) async {
            await systemReadGate?.future;
            return systemFiles[uri]!;
          },
          onRun: () => runCount++,
        ),
      ],
    );
    diagnostics = DiagnosticsViewModel(tabs: tabs!);
    await tabs!.openWorkspaceFile('lib/main.dart');
  });

  tearDown(() async {
    diagnostics?.dispose();
    diagnostics = null;
    tabs?.dispose();
    tabs = null;
    await workspace.changes.close();
  });

  void mountEditors(ClientTester tester, {TabsViewModel? viewModel}) {
    final editorTabs = viewModel ?? tabs!;
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
    });
    tester.pumpComponent(
      dom.div([
        dom.Style(styles: [...EditorStack.styles, ...MarkdownViewSwitch.styles, ...codemirrorStyles]),
        dom.div(
          styles: dom.Styles(display: .flex, width: 600.px, height: 240.px, flexDirection: .column),
          [
            ListenableBuilder(
              listenable: editorTabs,
              builder: (_) => EditorStack(
                openTabs: editorTabs.openTabs,
                activeFile: editorTabs.activeFile,
                overlay: const Component.fragment([]),
              ),
            ),
          ],
        ),
      ]),
    );
  }

  void mountEditorShell(ClientTester tester) {
    final panels = PanelLayoutController(mode: WorkspaceMode.standalone);
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      panels.dispose();
    });
    tester.pumpComponent(
      dom.div([
        dom.Style(
          styles: [
            ...EditorShell.styles,
            ...EditorStack.styles,
            ...SplitPanelState.styles,
            ...MarkdownViewSwitch.styles,
            ...codemirrorStyles,
          ],
        ),
        dom.div(
          styles: dom.Styles(display: .flex, width: 600.px, height: 240.px, flexDirection: .column),
          [
            ListenableBuilder(
              listenable: tabs!,
              builder: (_) => EditorShell(
                openTabs: tabs!.openTabs,
                activeFile: tabs!.activeFile,
                editorOverlay: const Component.fragment([]),
                onSwitchFile: tabs!.switchFile,
                onCloseFile: tabs!.closeFile,
                bottomPanel: const dom.div([]),
                panelController: panels,
              ),
            ),
          ],
        ),
      ]),
    );
  }

  Future<void> settleEditorLayout() async {
    await pumpEventQueue();
    // CodeMirror and scroll restoration finish on animation frames.
    for (var i = 0; i < 2; i++) {
      final frame = Completer<void>();
      web.window.requestAnimationFrame(((double _) => frame.complete()).toJS);
      await frame.future;
    }
    await pumpEventQueue();
  }

  test('missing workspace files report an opening error', () async {
    await expectLater(tabs!.openWorkspaceFile('missing.dart'), throwsStateError);
    expect(tabs!.errorMessage, 'Could not open missing.dart.');
  });

  test('cancelled system loads propagate without an error message', () async {
    final uri = Uri.parse('file:///sdk/core.dart');
    systemFiles[uri] = 'class Object {}';
    systemReadGate = Completer<void>();
    final opening = tabs!.openSystemFile(uri);
    final completed = expectLater(opening, throwsA(isA<TabOpenCancelledException>()));
    await Future<void>.delayed(Duration.zero);
    tabs!.disposeAllTabs();
    systemReadGate!.complete();
    await completed;
    expect(tabs!.errorMessage, isNull);
    expect(tabs!.openTabs, isEmpty);
  });

  test('opens main.dart with main.dart active', () {
    expect(
      tabs!.openTabs.map((tab) => tab.path),
      ['lib/main.dart'],
    );
    expect(tabs!.activeFile, 'lib/main.dart');
    expect((tabs!.activeTab! as WorkspaceCodeMirrorTab).isMarkdown, isFalse);
  });

  testClient('a relative Markdown link opens a new workspace tab', (tester) async {
    const readme = 'docs/README.md';
    const guide = 'docs/Guide one.md';
    workspace.files[readme] = '[**Guide**](Guide%20one.md#setup)';
    workspace.files[guide] = '# Setup';
    await tabs!.openWorkspaceFile(readme);
    mountEditors(tester);
    await pumpEventQueue();

    final click = web.MouseEvent('click', web.MouseEventInit(bubbles: true, cancelable: true));
    web.document.querySelector('.markdown-preview a strong')!.dispatchEvent(click);
    expect(click.defaultPrevented, isTrue);
    await pumpEventQueue();
    expect(tabs!.activeFile, guide);
    expect(web.document.querySelector('.editor-tab-slot.active .markdown-preview h1')?.textContent, 'Setup');
  });

  testClient('a root-relative Markdown link activates an existing workspace tab', (tester) async {
    const readme = 'example/docs/README.md';
    const entrypoint = 'example/lib/main.dart';
    late final TabsViewModel projectTabs;
    projectTabs = TabsViewModel(
      workspaceResourceApi: workspace,
      adapters: [
        CodeMirrorTabAdapter(
          projectRoot: 'example',
          onOpenLink: (sourcePath, href, preventDefault) => openEditorLink(
            sourcePath,
            href,
            projectRoot: 'example',
            tabs: projectTabs,
            preventDefault: preventDefault,
          ),
        ),
      ],
    );
    addTearDown(projectTabs.dispose);
    workspace.files[readme] = '[Entrypoint](/lib/main.dart)';
    workspace.files[entrypoint] = 'void main() {}';
    await projectTabs.openWorkspaceFile(entrypoint);
    final entrypointTab = projectTabs.activeTab;
    await projectTabs.openWorkspaceFile(readme);
    mountEditors(tester, viewModel: projectTabs);
    await pumpEventQueue();

    final click = web.MouseEvent('click', web.MouseEventInit(bubbles: true, cancelable: true));
    web.document.querySelector('.markdown-preview a')!.dispatchEvent(click);
    expect(click.defaultPrevented, isTrue);
    await pumpEventQueue();
    expect(projectTabs.activeTab, same(entrypointTab));
    expect(projectTabs.openTabs.map((tab) => tab.path), [entrypoint, readme]);
  });

  testClient('a missing Markdown project link leaves the Markdown tab active without an error', (tester) async {
    const readme = 'docs/README.md';
    workspace.files[readme] = '[Missing](../missing.md)';
    await tabs!.openWorkspaceFile(readme);
    mountEditors(tester);
    await pumpEventQueue();

    final click = web.MouseEvent('click', web.MouseEventInit(bubbles: true, cancelable: true));
    web.document.querySelector('.markdown-preview a')!.dispatchEvent(click);
    expect(click.defaultPrevented, isTrue);
    await pumpEventQueue();
    expect(tabs!.activeFile, readme);
    expect(tabs!.openTabs.map((tab) => tab.path), ['lib/main.dart', readme]);
    expect(tabs!.errorMessage, isNull);
  });

  testClient('Markdown preview cancels clicks before opening HTTP, HTTPS, and mailto links in new browser tabs', (
    tester,
  ) async {
    const urls = ['http://example.com/', 'https://example.com/', 'mailto:hello@example.com'];
    final open = 'open'.toJS;
    final originalOpen = web.window.getProperty<JSFunction>(open);
    late web.Event click;
    final opened = <(String, String, String, bool)>[];
    web.window.setProperty(
      open,
      ((JSString url, JSString target, JSString features) {
        opened.add((url.toDart, target.toDart, features.toDart, click.defaultPrevented));
      }).toJS,
    );
    addTearDown(() => web.window.setProperty(open, originalOpen));

    workspace.files['README.md'] = urls.map((url) => '[External]($url)').join('\n\n');
    await tabs!.openWorkspaceFile('README.md');
    mountEditors(tester);
    await pumpEventQueue();

    for (final url in urls) {
      // A generic event exercises the handler without triggering native navigation.
      click = web.Event('click', web.EventInit(bubbles: true, cancelable: true));
      web.document.querySelector('.markdown-preview a[href="$url"]')!.dispatchEvent(click);
    }
    expect([for (final (url, target, _, _) in opened) (url, target)], [for (final url in urls) (url, '_blank')]);
    for (final (_, _, features, defaultPrevented) in opened) {
      expect(defaultPrevented, isTrue);
      expect(features.split(',').map((feature) => feature.trim()).toSet(), {'noopener', 'noreferrer'});
    }
    await pumpEventQueue();
    expect(tabs!.activeFile, 'README.md');
    expect(tabs!.errorMessage, isNull);
  });

  testClient('Markdown preview cancels clicks on links that are neither external nor project files', (tester) async {
    const readme = 'README.md';
    const urls = ['#setup', '?raw=true', '//example.com/page', 'https:foo.md'];
    workspace.files[readme] = urls.map((url) => '[Link]($url)').join('\n\n');
    await tabs!.openWorkspaceFile(readme);
    mountEditors(tester);
    await pumpEventQueue();

    for (final url in urls) {
      // A generic event exercises the handler without triggering native navigation.
      final click = web.Event('click', web.EventInit(bubbles: true, cancelable: true));
      web.document.querySelector('.markdown-preview a[href="$url"]')!.dispatchEvent(click);
      expect(click.defaultPrevented, isTrue, reason: 'href: $url');
    }
    await pumpEventQueue();
    expect(tabs!.activeFile, readme);
    expect(tabs!.errorMessage, isNull);
  });

  testClient('Markdown preview renders project and external images and opens linked images', (tester) async {
    const oneByOnePngBase64 =
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
    final pngBytes = base64Decode(oneByOnePngBase64);
    final svgBytes = Uint8List.fromList(
      '<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><rect width="4" height="4"/></svg>'.codeUnits,
    );

    late final TabsViewModel projectTabs;
    projectTabs = TabsViewModel(
      workspaceResourceApi: workspace,
      adapters: [
        ImageTabAdapter(workspaceResourceApi: workspace),
        CodeMirrorTabAdapter(
          projectRoot: 'example',
          onOpenLink: (sourcePath, href, preventDefault) => openEditorLink(
            sourcePath,
            href,
            projectRoot: 'example',
            tabs: projectTabs,
            preventDefault: preventDefault,
          ),
        ),
      ],
    );
    addTearDown(projectTabs.dispose);

    const readme = 'example/docs/README.md';
    workspace.files[readme] = '''
[![Pixel](images/Pixel%20Art.png)](/assets/logo.svg)

![Root](/assets/logo.svg)

![External](https://example.invalid/logo.png)

![Outside](../../secret.png)

<picture>
  <source srcset="/assets/logo.svg 1x, images/Pixel%20Art.png 2x">
  <img src="images/Pixel%20Art.png" alt="Picture fallback">
</picture>
''';
    workspace.binaryFiles['example/docs/images/Pixel Art.png'] = pngBytes;
    workspace.binaryFiles['example/assets/logo.svg'] = svgBytes;
    workspace.binaryFiles['secret.png'] = pngBytes;

    await projectTabs.openWorkspaceFile(readme);
    mountEditors(tester, viewModel: projectTabs);
    await pumpEventQueue();

    final expectedPngUrl = 'data:image/png;base64,$oneByOnePngBase64';
    final expectedSvgUrl = 'data:image/svg+xml;base64,${base64Encode(svgBytes)}';

    final images = web.document.querySelectorAll('.markdown-preview img');
    final pixelImg = images.item(0)! as web.HTMLImageElement;
    final rootImg = images.item(1)! as web.HTMLImageElement;
    final externalImg = images.item(2)! as web.HTMLImageElement;
    final outsideImg = images.item(3)! as web.HTMLImageElement;
    final pictureImg = images.item(4)! as web.HTMLImageElement;
    final source = web.document.querySelector('.markdown-preview picture source')!;

    expect(pixelImg.getAttribute('src'), expectedPngUrl);
    expect(rootImg.getAttribute('src'), expectedSvgUrl);
    expect(externalImg.getAttribute('src'), 'https://example.invalid/logo.png');
    expect(outsideImg.hasAttribute('src'), isFalse);
    expect(pictureImg.getAttribute('src'), expectedPngUrl);
    expect(source.hasAttribute('srcset'), isFalse);

    if (!pixelImg.complete) {
      await web.EventStreamProviders.loadEvent.forTarget(pixelImg).first;
    }
    expect(pixelImg.naturalWidth, 1);
    expect(pixelImg.naturalHeight, 1);

    final click = web.MouseEvent('click', web.MouseEventInit(bubbles: true, cancelable: true));
    pixelImg.dispatchEvent(click);
    expect(click.defaultPrevented, isTrue);
    await pumpEventQueue();
    expect(projectTabs.activeFile, 'example/assets/logo.svg');
    expect(projectTabs.activeTab, isA<ImageTab>());
  });

  testClient('Markdown preview re-resolves relative images when its folder moves', (tester) async {
    final svgBytes = Uint8List.fromList('<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"/>'.codeUnits);
    final expectedUrl = 'data:image/svg+xml;base64,${base64Encode(svgBytes)}';

    workspace.files['docs/README.md'] = '![Diagram](diagram.svg)';
    workspace.binaryFiles['docs/diagram.svg'] = svgBytes;
    await tabs!.openWorkspaceFile('docs/README.md');
    mountEditors(tester);
    await pumpEventQueue();
    expect(web.document.querySelector('.markdown-preview img')!.getAttribute('src'), expectedUrl);

    workspace.moveFolder('docs/', 'guide/');
    await pumpEventQueue();
    expect(tabs!.activeFile, 'guide/README.md');
    expect(web.document.querySelector('.markdown-preview img')!.getAttribute('src'), expectedUrl);
  });

  testClient('Markdown opens in preview and switches modes with a floating action', (tester) async {
    workspace.files['README.MD'] = '# Original';
    await tabs!.openWorkspaceFile('README.MD');
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final editor = tab.editor;
    mountEditorShell(tester);
    await pumpEventQueue();

    expect(tab.presentationMode, PresentationMode.presentation);
    expect(web.document.querySelector('.markdown-preview h1')?.textContent, 'Original');
    expect(web.document.querySelector('.markdown-source')!.hasAttribute('hidden'), isTrue);
    final switcher = web.document.querySelector('.markdown-view-switch')!;
    expect(switcher.closest('.editor-stack'), isNotNull);
    expect(switcher.classList.contains('editor-floating-action'), isTrue);
    expect(web.document.querySelector('.editor-tab-bar .markdown-view-switch'), isNull);
    expect(switcher.querySelectorAll('button').length, 1);
    expect(switcher.querySelector('button')!.getAttribute('aria-label'), 'Edit');

    (switcher.querySelector('button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();
    expect(tab.presentationMode, PresentationMode.source);
    expect(switcher.querySelector('button')!.getAttribute('aria-label'), 'Preview');
    expect(web.document.querySelector('.markdown-source')!.hasAttribute('hidden'), isFalse);
    expect(web.document.querySelector('.markdown-rendered')!.hasAttribute('hidden'), isTrue);
    final originalHeading = web.document.querySelector('.markdown-preview h1')!;
    (switcher.querySelector('button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();
    expect(web.document.querySelector('.markdown-preview h1')!.isSameNode(originalHeading), isTrue);
    (switcher.querySelector('button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();
    editor.text = '# Edited';
    editor.view.dispatch(TransactionSpec(selection: EditorSelection.single(4)));
    (switcher.querySelector('button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(tab.presentationMode, PresentationMode.presentation);
    expect(web.document.querySelector('.markdown-preview h1')?.textContent, 'Edited');
    expect(web.document.querySelector('.markdown-preview h1')!.isSameNode(originalHeading), isFalse);
    expect(switcher.querySelector('button')!.getAttribute('aria-label'), 'Edit');
    expect(tab.editor, same(editor));
    expect(tab.hasUnsavedChanges, isTrue);
    expect(workspace.files['README.MD'], '# Original');
    await tab.save();
    expect(workspace.files['README.MD'], '# Edited');
    tabs!.switchFile('lib/main.dart');
    await pumpEventQueue();
    expect(web.document.querySelector('.markdown-view-switch'), isNull);
    tabs!.switchFile('README.MD');
    await pumpEventQueue();
    tab.setPresentationMode(PresentationMode.source);
    await pumpEventQueue();
    expect(editor.view.state.selection.main.head, 4);
  });

  test('Markdown mode belongs to each tab and survives closing and reopening', () async {
    workspace.files['README.md'] = '# Readme';
    workspace.files['other.markdown'] = '# Other';
    await tabs!.openWorkspaceFile('README.md');
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    tab.setPresentationMode(PresentationMode.source);
    await tabs!.openWorkspaceFile('other.markdown');
    expect((tabs!.activeTab! as WorkspaceCodeMirrorTab).presentationMode, PresentationMode.presentation);
    tabs!.switchFile('README.md');
    expect(tab.presentationMode, PresentationMode.source);
    expect(tabs!.closeFile('README.md'), isTrue);
    expect(tabs!.getTab('README.md'), same(tab));
    await tabs!.openWorkspaceFile('README.md');
    final reopened = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    expect(reopened, same(tab));
    expect(reopened.editor, same(tab.editor));
    expect(reopened.presentationMode, PresentationMode.source);
  });

  test('non-Markdown tabs cannot enter preview mode', () {
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    tab.setPresentationMode(PresentationMode.presentation);
    expect(tab.presentationMode, PresentationMode.source);
  });

  for (final preferredMode in PresentationMode.values) {
    test('cached Markdown tabs remember $preferredMode across file type renames', () async {
      workspace.files['README.md'] = '# Readme';
      await tabs!.openWorkspaceFile('README.md');
      final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
      final editor = tab.editor;
      tab.setPresentationMode(preferredMode);
      expect(tabs!.closeFile('README.md'), isTrue);

      workspace.moveFile('README.md', 'renamed.dart');
      await pumpEventQueue();
      expect(tabs!.getTab('renamed.dart'), same(tab));
      expect(tab.presentationMode, PresentationMode.source);
      expect(tab.path, 'renamed.dart');
      expect(tab.codeActionsController.file, 'renamed.dart');

      workspace.moveFile('renamed.dart', 'renamed.markdown');
      await pumpEventQueue();
      await tabs!.openWorkspaceFile('renamed.markdown');
      expect(tabs!.activeTab, same(tab));
      expect(tab.editor, same(editor));
      expect(tab.presentationMode, preferredMode);
    });
  }

  testClient('renaming an active source tab to Markdown preserves editing and offers preview', (tester) async {
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final editor = tab.editor;
    mountEditorShell(tester);
    await settleEditorLayout();
    tab.goToPosition(0, 4);
    expect(web.document.querySelector('.markdown-view-switch'), isNull);

    workspace.moveFile('lib/main.dart', 'README.md');
    await settleEditorLayout();
    expect(tabs!.activeTab, same(tab));
    expect(tabs!.activeFile, 'README.md');
    expect(tab.isMarkdown, isTrue);
    expect(tab.presentationMode, PresentationMode.source);
    expect(tab.editor, same(editor));
    expect(editor.view.state.selection.main.head, 4);
    final button = web.document.querySelector('.markdown-view-switch button')! as web.HTMLButtonElement;
    expect(button.getAttribute('aria-label'), 'Preview');
    expect(web.document.querySelector('.markdown-source')!.hasAttribute('hidden'), isFalse);

    button.click();
    await pumpEventQueue();
    expect(tab.presentationMode, PresentationMode.presentation);
    expect(button.getAttribute('aria-label'), 'Edit');
    expect(web.document.querySelector('.markdown-source')!.hasAttribute('hidden'), isTrue);
  });

  for (final mode in PresentationMode.values) {
    testClient('renaming .md to .markdown retains $mode and the active switch works', (tester) async {
      workspace.files['README.md'] = '# Readme';
      await tabs!.openWorkspaceFile('README.md');
      final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
      final editor = tab.editor;
      tab.setPresentationMode(PresentationMode.source);
      mountEditorShell(tester);
      await settleEditorLayout();
      editor.text = '# Edited';
      expect(tab.hasUnsavedChanges, isTrue);
      tab.goToPosition(0, 4);
      tab.setPresentationMode(mode);
      await settleEditorLayout();
      final oldButton = web.document.querySelector('.markdown-view-switch button')!;

      workspace.moveFile('README.md', 'README.markdown');
      await settleEditorLayout();
      expect(tabs!.activeFile, 'README.markdown');
      expect(tabs!.activeTab, same(tab));
      expect(tabs!.getTab('README.md'), isNull);
      expect(tab.editor, same(editor));
      expect(editor.filePath, 'README.markdown');
      expect(tab.codeActionsController.file, 'README.markdown');
      expect(tab.presentationMode, mode);
      expect(tab.content, '# Edited');
      expect(editor.view.state.selection.main.head, 4);
      final button = web.document.querySelector('.markdown-view-switch button')! as web.HTMLButtonElement;
      expect(oldButton.isConnected, isFalse);
      expect(web.document.querySelectorAll('.markdown-view-switch').length, 1);
      expect(button.getAttribute('aria-label'), mode == PresentationMode.source ? 'Preview' : 'Edit');
      expect(
        web.document.querySelector('.markdown-source')!.hasAttribute('hidden'),
        mode == PresentationMode.presentation,
      );

      button.click();
      await settleEditorLayout();
      expect(
        tab.presentationMode,
        mode == PresentationMode.source ? PresentationMode.presentation : PresentationMode.source,
      );
      expect(button.getAttribute('aria-label'), mode == PresentationMode.source ? 'Edit' : 'Preview');
      expect(editor.view.state.selection.main.head, 4);
      await tab.save();
      expect(workspace.files['README.markdown'], '# Edited');
      expect(workspace.files.containsKey('README.md'), isFalse);
    });

    testClient('folder moves retain active $mode, inactive and cached Markdown tabs', (tester) async {
      workspace.files.addAll({
        'docs/nested/active.md': '# Active',
        'docs/inactive.markdown': '# Inactive',
        'docs/cached.md': '# Cached',
        'docs-other/untouched.md': '# Untouched',
      });
      await tabs!.openWorkspaceFile('docs/cached.md');
      final cached = tabs!.activeTab! as WorkspaceCodeMirrorTab;
      final cachedEditor = cached.editor;
      cached.setPresentationMode(PresentationMode.source);
      expect(tabs!.closeFile(cached.path), isTrue);
      await tabs!.openWorkspaceFile('docs/inactive.markdown');
      final inactive = tabs!.activeTab! as WorkspaceCodeMirrorTab;
      final inactiveEditor = inactive.editor;
      await tabs!.openWorkspaceFile('docs-other/untouched.md');
      final untouched = tabs!.activeTab!;
      await tabs!.openWorkspaceFile('docs/nested/active.md');
      final active = tabs!.activeTab! as WorkspaceCodeMirrorTab;
      final activeEditor = active.editor;
      active.setPresentationMode(mode);
      mountEditorShell(tester);
      await settleEditorLayout();

      workspace.moveFolder('docs/', 'guide/');
      await settleEditorLayout();
      expect(tabs!.activeFile, 'guide/nested/active.md');
      expect(tabs!.activeTab, same(active));
      expect(tabs!.openTabs.map((tab) => tab.path), [
        'lib/main.dart',
        'guide/inactive.markdown',
        'docs-other/untouched.md',
        'guide/nested/active.md',
      ]);
      for (final (tab, editor, oldPath, newPath, expectedMode) in [
        (active, activeEditor, 'docs/nested/active.md', 'guide/nested/active.md', mode),
        (inactive, inactiveEditor, 'docs/inactive.markdown', 'guide/inactive.markdown', PresentationMode.presentation),
        (cached, cachedEditor, 'docs/cached.md', 'guide/cached.md', PresentationMode.source),
      ]) {
        expect(tabs!.getTab(oldPath), isNull);
        expect(tabs!.getTab(newPath), same(tab));
        expect(tab.editor, same(editor));
        expect(editor.filePath, newPath);
        expect(tab.codeActionsController.file, newPath);
        expect(tab.presentationMode, expectedMode);
      }
      expect(tabs!.getTab('docs-other/untouched.md'), same(untouched));
      final button = web.document.querySelector('.markdown-view-switch button')! as web.HTMLButtonElement;
      expect(button.getAttribute('aria-label'), mode == PresentationMode.source ? 'Preview' : 'Edit');
      button.click();
      await pumpEventQueue();
      expect(button.getAttribute('aria-label'), mode == PresentationMode.source ? 'Edit' : 'Preview');

      tabs!.switchFile('guide/inactive.markdown');
      await pumpEventQueue();
      expect(web.document.querySelector('.editor-tab-slot.active .markdown-preview h1')?.textContent, 'Inactive');
      expect(web.document.querySelector('.markdown-view-switch button')!.getAttribute('aria-label'), 'Edit');

      await tabs!.openWorkspaceFile('guide/cached.md');
      await settleEditorLayout();
      expect(tabs!.activeTab, same(cached));
      expect(cached.editor, same(cachedEditor));
      expect(cached.presentationMode, PresentationMode.source);
      final cachedButton = web.document.querySelector('.markdown-view-switch button')! as web.HTMLButtonElement;
      expect(cachedButton.getAttribute('aria-label'), 'Preview');
      cachedButton.click();
      await pumpEventQueue();
      expect(cached.presentationMode, PresentationMode.presentation);
      expect(cachedButton.getAttribute('aria-label'), 'Edit');
      expect(web.document.querySelector('.editor-tab-slot.active .markdown-preview h1')?.textContent, 'Cached');
    });
  }

  testClient('preview and active or inactive renames retain source selection and scroll', (tester) async {
    workspace.files['README.md'] = List.generate(160, (i) => '# Line $i').join('\n');
    await tabs!.openWorkspaceFile('README.md');
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final editor = tab.editor;
    tab.setPresentationMode(PresentationMode.source);
    mountEditorShell(tester);
    await settleEditorLayout();
    tab.goToPosition(35, 3);
    await settleEditorLayout();
    editor.view.scrollDOM.scrollTop = 350;
    final saved = editor.saveViewState();
    expect(saved.scrollTop, greaterThan(0));

    tab.setPresentationMode(PresentationMode.presentation);
    await settleEditorLayout();
    expect(tab.container.getClientRects().length, 0);
    tabs!.switchFile('lib/main.dart');
    await settleEditorLayout();
    workspace.moveFile('README.md', 'renamed.dart');
    await settleEditorLayout();
    expect(tab.presentationMode, PresentationMode.source);
    expect(tabs!.activeFile, 'lib/main.dart');
    tabs!.switchFile('renamed.dart');
    await settleEditorLayout();

    expect(web.document.querySelector('.markdown-view-switch'), isNull);
    expect(tab.editor, same(editor));
    expect(tab.container.isConnected, isTrue);
    expect(tab.container.getClientRects().length, greaterThan(0));
    expect(editor.view.state.selection.main.head, saved.selection.main.head);
    expect(editor.view.scrollDOM.scrollTop, closeTo(saved.scrollTop, 1));

    workspace.moveFile('renamed.dart', 'README.markdown');
    await settleEditorLayout();
    expect(tabs!.activeFile, 'README.markdown');
    expect(tab.presentationMode, PresentationMode.presentation);
    expect(tab.container.getClientRects().length, 0);
    final previewButton = web.document.querySelector('.markdown-view-switch button')! as web.HTMLButtonElement;
    expect(previewButton.getAttribute('aria-label'), 'Edit');
    previewButton.click();
    await settleEditorLayout();
    expect(tab.presentationMode, PresentationMode.source);
    expect(previewButton.getAttribute('aria-label'), 'Preview');
    previewButton.click();
    await settleEditorLayout();
    expect(tab.presentationMode, PresentationMode.presentation);
    workspace.moveFile('README.markdown', 'final.dart');
    await settleEditorLayout();
    expect(tabs!.activeFile, 'final.dart');
    expect(tab.presentationMode, PresentationMode.source);
    expect(web.document.querySelector('.markdown-view-switch'), isNull);
    expect(tab.container.isConnected, isTrue);
    expect(tab.container.getClientRects().length, greaterThan(0));
    expect(editor.view.state.selection.main.head, saved.selection.main.head);
    expect(editor.view.scrollDOM.scrollTop, closeTo(saved.scrollTop, 1));
  });

  testClient('rapid mode changes restore source on the same editor DOM', (tester) async {
    workspace.files['README.md'] = List.generate(160, (i) => '# Line $i').join('\n');
    await tabs!.openWorkspaceFile('README.md');
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final editor = tab.editor;
    tab.setPresentationMode(PresentationMode.source);
    mountEditors(tester);
    await settleEditorLayout();
    tab.goToPosition(35, 3);
    await settleEditorLayout();
    editor.view.scrollDOM.scrollTop = 350;
    final saved = editor.saveViewState();
    final editorDom = editor.view.dom;

    tab.setPresentationMode(PresentationMode.presentation);
    await settleEditorLayout();
    for (var i = 0; i < 5; i++) {
      tab.setPresentationMode(PresentationMode.source);
      tab.setPresentationMode(PresentationMode.presentation);
    }
    tab.setPresentationMode(PresentationMode.source);
    await settleEditorLayout();

    expect(tab.presentationMode, PresentationMode.source);
    expect(tab.editor, same(editor));
    expect(editor.view.dom.isSameNode(editorDom), isTrue);
    expect(tab.container.isConnected, isTrue);
    expect(tab.container.getClientRects().length, greaterThan(0));
    expect(editor.view.state.selection.main.head, saved.selection.main.head);
    expect(editor.view.scrollDOM.scrollTop, closeTo(saved.scrollTop, 1));
  });

  testClient('system Markdown files remain read-only source tabs', (tester) async {
    workspace.files['README.md'] = '# Workspace readme';
    await tabs!.openWorkspaceFile('README.md');
    mountEditorShell(tester);
    await pumpEventQueue();
    expect(web.document.querySelector('.markdown-view-switch'), isNotNull);

    final uri = Uri.parse('file:///pub-cache/example/README.md');
    systemFiles[uri] = '# System readme';
    await tabs!.openSystemFile(uri);
    final tab = tabs!.activeTab! as SystemCodeMirrorTab;
    await pumpEventQueue();
    expect(tab.content, '# System readme');
    expect(tab.isReadOnly, isTrue);
    expect(web.document.querySelector('.editor-tab-slot.active .cm-editor'), isNotNull);
    expect(web.document.querySelector('.editor-tab-slot.active .markdown-preview'), isNull);
    expect(web.document.querySelector('.markdown-view-switch'), isNull);
  });

  testClient('opens system URIs as navigable read-only tabs', (tester) async {
    final uri = Uri.parse('file:///pub-cache/example/lib/example.dart');
    systemFiles[uri] = 'class Example {}';

    await tabs!.openSystemFile(uri);
    final tab = tabs!.activeTab! as SystemCodeMirrorTab;
    tester.pumpComponent(tab.build());
    await pumpEventQueue();

    expect(tabs!.activeFile, uri.toString());
    expect(tab.origin, EditorTabOrigin.system);
    expect(tab.origin.isReadOnly, isTrue);
    expect(tab.keepAlive, isFalse);
    expect(tab.content, 'class Example {}');
    expect(tab.editor.view.contentDOM.contentEditable, 'true');
    expect(tab.hasUnsavedChanges, isFalse);

    tab.editor.text = 'changed';
    expect(tab.content, 'class Example {}');
    final filesBeforeSave = Map<String, String>.of(workspace.files);
    await tab.save();
    expect(workspace.files, filesBeforeSave);
    tab.goToPosition(0, 6);
    expect(tab.editor.view.state.selection.main.head, 6);

    final contextMenuEvent = web.MouseEvent(
      'contextmenu',
      web.MouseEventInit(bubbles: true, cancelable: true),
    );
    tab.container.dispatchEvent(contextMenuEvent);
    expect(contextMenuEvent.defaultPrevented, isFalse);

    final isMac =
        web.window.navigator.platform.toLowerCase().contains('mac') ||
        web.window.navigator.userAgent.toLowerCase().contains('mac');
    tab.editor.focus();
    final saveEvent = web.KeyboardEvent(
      'keydown',
      web.KeyboardEventInit(
        key: 's',
        ctrlKey: !isMac,
        metaKey: isMac,
        bubbles: true,
        cancelable: true,
      ),
    );
    tab.editor.view.contentDOM.dispatchEvent(saveEvent);
    expect(saveEvent.defaultPrevented, isTrue);

    tab.editor.view.contentDOM.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: 'Enter',
          ctrlKey: !isMac,
          metaKey: isMac,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );
    expect(runCount, 1);

    expect(tabs!.closeFile(uri.toString()), isTrue);
    expect(tabs!.getTab(uri.toString()), isNull);
    expect(tab.dispose, returnsNormally);
  });

  test('workspace tabs support edits, discard, and saving after rename', () async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    final tab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    expect(tab.origin, EditorTabOrigin.workspace);
    expect(tab.origin.isReadOnly, isFalse);
    expect(tab.keepAlive, isTrue);

    await tab.applyEdits([
      {
        'range': {
          'start': {'line': 0, 'character': 6},
          'end': {'line': 0, 'character': 10},
        },
        'newText': 'updated',
      },
    ]);
    expect(tab.content, 'name: updated');
    expect(tab.hasUnsavedChanges, isTrue);
    tab.discardUnsavedChanges();
    expect(tab.content, 'name: test');
    expect(tab.hasUnsavedChanges, isFalse);

    tab.rename('renamed.yaml');
    expect(tab.editor.filePath, 'renamed.yaml');
    expect(tab.codeActionsController.file, 'renamed.yaml');
    tab.editor.text = 'name: renamed';
    await tab.save();
    expect(workspace.files['renamed.yaml'], 'name: renamed');
    expect(workspace.files['pubspec.yaml'], 'name: test');
    expect(tab.hasUnsavedChanges, isFalse);
  });

  test('reports and rethrows system file load failures', () async {
    final uri = Uri.parse('file:///pub-cache/missing.dart');

    await expectLater(
      tabs!.openSystemFile(uri),
      throwsA(anything),
    );

    expect(tabs!.errorMessage, 'Could not open missing.dart.');
    expect(tabs!.activeFile, 'lib/main.dart');
  });

  test('workspace load failures are reported and rethrown, and success clears the message', () async {
    final error = StateError('internal read failure');
    workspace.readError = error;

    await expectLater(
      tabs!.openWorkspaceFile('pubspec.yaml'),
      throwsA(same(error)),
    );
    expect(tabs!.errorMessage, 'Could not open pubspec.yaml.');
    expect(tabs!.activeFile, 'lib/main.dart');

    workspace.readError = null;
    await tabs!.openWorkspaceFile('pubspec.yaml');
    expect(tabs!.errorMessage, isNull);
    expect(tabs!.activeFile, 'pubspec.yaml');
  });

  test('diagnostic navigation activates the target and keeps the requested position', () async {
    await diagnostics!.openDiagnostic(
      'pubspec.yaml',
      const Diagnostic(
        line: 0,
        character: 4,
        message: 'Test problem',
        severity: DiagnosticSeverity.error,
      ),
    );
    await pumpEventQueue();

    expect(tabs!.activeFile, 'pubspec.yaml');
    final pubspecTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    expect(pubspecTab.editor.view.state.selection.main.head, 4);
  });

  test('diagnostic navigation reports read failures and keeps the active tab', () async {
    workspace.files['broken.dart'] = 'void main() {}';
    workspace.readError = StateError('internal read failure');

    await expectLater(
      diagnostics!.openDiagnostic(
        'broken.dart',
        const Diagnostic(
          line: 0,
          character: 0,
          message: 'Test problem',
          severity: DiagnosticSeverity.error,
        ),
      ),
      throwsA(same(workspace.readError)),
    );
    await pumpEventQueue();

    expect(tabs!.errorMessage, 'Could not open broken.dart.');
    expect(tabs!.activeFile, 'lib/main.dart');
  });

  test('allows every clean tab including the last tab to close', () async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    expect(tabs!.closeFile('lib/main.dart'), isTrue);
    expect(tabs!.activeFile, 'pubspec.yaml');

    expect(tabs!.closeFile('pubspec.yaml'), isTrue);
    expect(tabs!.openTabs, isEmpty);
    expect(tabs!.activeTab, isNull);
    expect(tabs!.activeFile, isEmpty);
  });

  test('requires explicit discard permission for a dirty tab', () {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    mainTab.editor.text = '${mainTab.content}\n// dirty';

    expect(tabs!.closeFile('lib/main.dart'), isFalse);
    expect(tabs!.openTabs.map((tab) => tab.path), contains('lib/main.dart'));
    expect(mainTab.hasUnsavedChanges, isTrue);

    expect(
      tabs!.closeFile('lib/main.dart', discardChanges: true),
      isTrue,
    );
    expect(mainTab.hasUnsavedChanges, isFalse);
    expect(mainTab.content, 'void main() {}');
  });

  test('save-all writes dirty YAML without formatting', () async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    final pubspecTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    pubspecTab.editor.text = '${pubspecTab.content}\nversion: 1.0.0';

    await tabs!.saveAllTabs();

    expect(
      workspace.files['pubspec.yaml'],
      'name: test\nversion: 1.0.0',
    );
    expect(pubspecTab.hasUnsavedChanges, isFalse);
  });

  test('save-all errors hide internal details', () async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    final pubspecTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    pubspecTab.editor.text = '${pubspecTab.content}\nversion: 1.0.0';
    workspace.writeError = StateError('internal write failure');

    await expectLater(
      tabs!.saveAllTabs(),
      throwsA(isA<StateError>()),
    );
    await pumpEventQueue();

    expect(tabs!.errorMessage, 'Could not save all files.');
    expect(tabs!.errorMessage, isNot(contains('Bad state')));
  });

  testClient('autosaves dirty tab when editor loses focus', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final outsideButton = web.HTMLButtonElement();
    web.document.body!.appendChild(mainTab.container);
    web.document.body!.appendChild(outsideButton);
    addTearDown(() {
      mainTab.container.remove();
      outsideButton.remove();
    });

    mainTab.editor.text = 'void main() { print("autosaved"); }';
    expect(mainTab.hasUnsavedChanges, isTrue);

    mainTab.editor.focus();
    await pumpEventQueue();
    outsideButton.focus();
    await pumpEventQueue();

    expect(mainTab.hasUnsavedChanges, isFalse);
    expect(workspace.files['lib/main.dart'], 'void main() { print("autosaved"); }');
  });

  testClient('autosaves dirty tab when switching tabs', (tester) async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    tabs!.switchFile('lib/main.dart');
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    mainTab.editor.text = 'void main() { print("switched"); }';
    expect(mainTab.hasUnsavedChanges, isTrue);

    tabs!.switchFile('pubspec.yaml');
    await pumpEventQueue();

    expect(mainTab.hasUnsavedChanges, isFalse);
    expect(workspace.files['lib/main.dart'], 'void main() { print("switched"); }');
  });

  testClient('renders one dirty indicator and a close action for every tab', (tester) async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    tabs!.switchFile('lib/main.dart');
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    mainTab.editor.text = '${mainTab.content}\n// dirty';

    tester.pumpComponent(
      EditorTabBar(
        openTabs: tabs!.openTabs,
        activeFile: tabs!.activeFile,
        onSwitchFile: tabs!.switchFile,
        onCloseFile: tabs!.closeFile,
      ),
    );

    expect(web.document.querySelectorAll('.editor-tab-dirty-dot').length, 1);
    expect(web.document.querySelectorAll('.editor-tab-action.save').length, 0);
    expect(web.document.querySelectorAll('.editor-tab-action.close').length, 2);
  });

  testClient('dirty close honors cancellation and confirmed discard', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    mainTab.editor.text = '${mainTab.content}\n// dirty';
    var shouldDiscard = false;

    tester.pumpComponent(
      EditorTabBar(
        openTabs: tabs!.openTabs,
        activeFile: tabs!.activeFile,
        onSwitchFile: tabs!.switchFile,
        onCloseFile: tabs!.closeFile,
        confirmDiscard: (_) => shouldDiscard,
      ),
    );

    final closeButton = web.document.querySelector('[aria-label="Close main.dart"]')! as web.HTMLButtonElement;
    closeButton.click();
    await pumpEventQueue();
    expect(tabs!.openTabs.map((tab) => tab.path), contains('lib/main.dart'));

    shouldDiscard = true;
    closeButton.click();
    await pumpEventQueue();
    expect(tabs!.openTabs.map((tab) => tab.path), isNot(contains('lib/main.dart')));
    expect(mainTab.hasUnsavedChanges, isFalse);
  });

  testClient('closing all tabs leaves an empty editor stack', (tester) async {
    await tabs!.openWorkspaceFile('pubspec.yaml');
    tabs!
      ..closeFile('lib/main.dart')
      ..closeFile('pubspec.yaml');

    tester.pumpComponent(
      EditorStack(
        openTabs: tabs!.openTabs,
        activeFile: tabs!.activeFile,
        overlay: const Component.fragment([]),
      ),
    );

    expect(web.document.querySelectorAll('.editor-tab-slot').length, 0);
  });

  testClient('quick-fix panel renders choices and applies the selected action', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final controller = mainTab.codeActionsController
      ..showFloatingPanel = true
      ..codeActions = [
        LSPCodeAction({'title': 'Use const', 'kind': 'quickfix'}.jsify() as JSObject),
        LSPCodeAction({'title': 'Suppress lint', 'kind': 'quickfix'}.jsify() as JSObject),
      ];

    tester.pumpComponent(mainTab.build());
    await pumpEventQueue();

    final buttons = web.document.querySelectorAll('.code-action-btn');
    expect(buttons.length, 2);
    expect(buttons.item(0)!.textContent, 'Use const');
    expect(buttons.item(1)!.textContent, 'Suppress lint');
    expect(web.document.activeElement, equals(buttons.item(0)));

    buttons
        .item(0)!
        .dispatchEvent(
          web.KeyboardEvent(
            'keydown',
            web.KeyboardEventInit(key: 'ArrowDown', bubbles: true, cancelable: true),
          ),
        );
    expect(web.document.activeElement, equals(buttons.item(1)));

    buttons
        .item(1)!
        .dispatchEvent(
          web.KeyboardEvent(
            'keydown',
            web.KeyboardEventInit(key: 'ArrowUp', bubbles: true, cancelable: true),
          ),
        );
    expect(web.document.activeElement, equals(buttons.item(0)));

    buttons
        .item(0)!
        .dispatchEvent(
          web.KeyboardEvent(
            'keydown',
            web.KeyboardEventInit(key: 'ArrowDown', bubbles: true, cancelable: true),
          ),
        );

    buttons
        .item(1)!
        .dispatchEvent(
          web.KeyboardEvent(
            'keydown',
            web.KeyboardEventInit(key: 'Enter', bubbles: true, cancelable: true),
          ),
        );
    await pumpEventQueue();

    expect(controller.showFloatingPanel, isFalse);
    expect(controller.codeActions, isNull);
  });

  testClient('Escape closes the quick-fix panel and restores editor focus', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final controller = mainTab.codeActionsController
      ..showFloatingPanel = true
      ..codeActions = [
        LSPCodeAction({'title': 'Use const', 'kind': 'quickfix'}.jsify() as JSObject),
        LSPCodeAction({'title': 'Suppress lint', 'kind': 'quickfix'}.jsify() as JSObject),
      ];

    tester.pumpComponent(mainTab.build());
    await pumpEventQueue();

    web.document.activeElement!.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(key: 'Escape', bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();

    expect(controller.showFloatingPanel, isFalse);
    expect(web.document.activeElement, equals(mainTab.editor.view.dom.querySelector('.cm-content')));
  });

  testClient('quick-fix panel reports no results and closes on outside click', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final controller = mainTab.codeActionsController
      ..showFloatingPanel = true
      ..codeActions = [];

    tester.pumpComponent(CodeActionPanel(controller: controller));
    await pumpEventQueue();

    expect(web.document.querySelector('.code-action-empty-item')!.textContent, 'No code actions available');

    web.document.body!.dispatchEvent(
      web.MouseEvent('mousedown', web.MouseEventInit(bubbles: true)),
    );
    await pumpEventQueue();

    expect(controller.showFloatingPanel, isFalse);
  });

  testClient('quick-fix panel adjusts position above when near screen bottom', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    final controller = mainTab.codeActionsController
      ..showFloatingPanel = true
      ..panelLeft = 50
      ..panelTop = (web.window.innerHeight - 20).toDouble()
      ..anchorTop = (web.window.innerHeight - 40).toDouble()
      ..anchorBottom = (web.window.innerHeight - 20).toDouble()
      ..codeActions = [
        LSPCodeAction({'title': 'Wrap with Center', 'kind': 'refactor'}.jsify() as JSObject),
        LSPCodeAction({'title': 'Wrap with Container', 'kind': 'refactor'}.jsify() as JSObject),
      ];

    tester.pumpComponent(CodeActionPanel(controller: controller));
    await pumpEventQueue();

    final panel = web.document.querySelector('.code-action-floating-panel') as web.HTMLElement;
    final topStyle = panel.style.top;
    expect(topStyle, isNotEmpty);
    final topValue = double.parse(topStyle.replaceAll('px', ''));
    expect(topValue, lessThan(controller.anchorTop));
  });

  testClient('right-click contextmenu positions cursor when outside selection', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    mainTab.editor.text = 'void main() {\n  print("hello");\n}';
    // Set selection initially at position 0
    mainTab.editor.view.dispatch(
      TransactionSpec(selection: EditorSelection.single(0)),
    );

    // Get coords for position 10
    final coords = mainTab.editor.view.coordsAtPos(10);
    if (coords != null) {
      mainTab.container.dispatchEvent(
        web.MouseEvent(
          'contextmenu',
          web.MouseEventInit(
            bubbles: true,
            cancelable: true,
            clientX: ((coords.left + coords.right) / 2).round(),
            clientY: ((coords.top + coords.bottom) / 2).round(),
          ),
        ),
      );
      await pumpEventQueue();

      expect(mainTab.editor.view.state.selection.main.anchor, 10);
    }
  });

  testClient('right-click contextmenu preserves selection when inside existing selection', (tester) async {
    final mainTab = tabs!.activeTab! as WorkspaceCodeMirrorTab;
    mainTab.editor.text = 'void main() {\n  print("hello");\n}';
    // Set selection from 5 to 15
    mainTab.editor.view.dispatch(
      TransactionSpec(selection: EditorSelection.single(5, 15)),
    );

    // Get coords for position 10 (inside range 5..15)
    final coords = mainTab.editor.view.coordsAtPos(10);
    if (coords != null) {
      mainTab.container.dispatchEvent(
        web.MouseEvent(
          'contextmenu',
          web.MouseEventInit(
            bubbles: true,
            cancelable: true,
            clientX: ((coords.left + coords.right) / 2).round(),
            clientY: ((coords.top + coords.bottom) / 2).round(),
          ),
        ),
      );
      await pumpEventQueue();

      expect(mainTab.editor.view.state.selection.main.from, 5);
      expect(mainTab.editor.view.state.selection.main.to, 15);
    }
  });
}
