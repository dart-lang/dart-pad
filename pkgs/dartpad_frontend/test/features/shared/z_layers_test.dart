// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:js_interop';

import 'package:codemirror_dart/codemirror_dart.dart' show LSPCodeAction;
import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/features/editor/codemirror/codemirror_styles.dart';
import 'package:dartpad_frontend/features/editor/components/code_action_panel.dart';
import 'package:dartpad_frontend/features/editor/components/editor_floating_action.dart';
import 'package:dartpad_frontend/features/editor/components/editor_shell.dart';
import 'package:dartpad_frontend/features/editor/components/error_toast.dart';
import 'package:dartpad_frontend/features/filetree/file_tree_view.dart';
import 'package:dartpad_frontend/features/shared/components/app_bar.dart';
import 'package:dartpad_frontend/features/shared/components/command_palette.dart';
import 'package:dartpad_frontend/features/shared/components/context_menu.dart';
import 'package:dartpad_frontend/features/shared/components/dropdown_menu.dart';
import 'package:dartpad_frontend/features/shared/components/error_dialog.dart';
import 'package:dartpad_frontend/features/shared/components/shortcuts_dialog.dart';
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/components/task_status_indicator.dart';
import 'package:dartpad_frontend/features/shared/node_container.dart';
import 'package:dartpad_frontend/features/workspace/workspace_layout.dart';
import 'package:jaspr/dom.dart' as dom;
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

/// The stacking context an overlay is mounted in, matching the app's DOM.
enum _Context {
  /// The app shell, which compares layers document-wide.
  app,

  /// The workspace layout, which holds the file tree next to the editor shell.
  workspace,

  /// The editor shell, which paints all editor layers at one app layer.
  editorShell,

  /// The CodeMirror editor, where CodeMirror mounts its panels and tooltips.
  codeMirror,

  /// CodeMirror's scroller, a stacking context that holds the gutters.
  codeMirrorScroller,
}

/// An element that can overlap the code actions menu.
///
/// The `path` lists the elements from the `context` down to the overlay, as
/// CSS classes or `#id`s, so that the component's real selectors apply.
typedef _Overlay = ({String name, _Context context, List<String> path});

/// Editor overlays that the code actions menu must paint above.
const _belowCodeActions = <_Overlay>[
  (name: 'CodeMirror gutters', context: .codeMirrorScroller, path: ['cm-gutters']),
  (name: 'CodeMirror rename panel', context: .codeMirror, path: ['cm-panels cm-panels-bottom']),
  (name: 'CodeMirror tooltip', context: .codeMirror, path: ['cm-tooltip cm-tooltip-hover']),
  (name: 'editor breadcrumbs', context: .editorShell, path: ['#editor-navigation-panel', 'editor-breadcrumbs']),
  (name: 'editor floating action', context: .editorShell, path: ['editor-floating-action']),
  (name: 'editor error toast', context: .editorShell, path: ['editor-error-toast']),
];

/// App overlays that must paint above the code actions menu.
const _aboveCodeActions = <_Overlay>[
  (name: 'small-screen file tree drawer', context: .workspace, path: ['file-tree-panel']),
  (name: 'status bar popover', context: .app, path: ['task-status-popover']),
  (name: 'app bar dropdown', context: .app, path: ['app-bar-container', 'dropdown-menu']),
  (name: 'context menu', context: .app, path: ['context-menu']),
  (name: 'shortcuts dialog', context: .app, path: ['shortcuts-dialog-backdrop']),
  (name: 'error dialog', context: .app, path: ['error-dialog-backdrop']),
  (name: 'command palette', context: .app, path: ['command-palette-backdrop']),
];

/// App overlays that can overlap each other, from the bottom to the top layer.
const _appLayerOrder = <_Overlay>[
  (name: 'small-screen file tree drawer', context: .workspace, path: ['file-tree-panel']),
  (name: 'app bar', context: .app, path: ['app-bar-container']),
  (name: 'status bar popover', context: .app, path: ['task-status-popover']),
  (name: 'context menu', context: .app, path: ['context-menu']),
  (name: 'shortcuts dialog', context: .app, path: ['shortcuts-dialog-backdrop']),
  (name: 'command palette', context: .app, path: ['command-palette-backdrop']),
];

/// Verifies the effective paint order of overlapping layers by hit-testing.
///
/// z-index values are only comparable within one stacking context, so the
/// tests mount each overlay in the context the app uses and check which
/// element the browser reports at points inside the code actions menu.
///
/// The DOM only reproduces the elements that create stacking contexts today.
/// When an ancestor between the app shell and CodeMirror starts creating one,
/// mirror it in [main]'s skeleton so the tests keep matching the app.
void main() {
  late web.HTMLDivElement editorContainer;
  late CodeMirrorEditor editor;
  late CodeActionsController codeActions;

  setUpAll(() async {
    final script = web.HTMLScriptElement()..src = 'packages/codemirror_dart/assets/codemirror-dart.bundle.min.js';
    final loaded = web.EventStreamProviders.loadEvent.forTarget(script).first;
    web.document.head!.appendChild(script);
    await loaded;
  });

  setUp(() {
    editorContainer = web.HTMLDivElement()..className = 'editor-container';
    editor = CodeMirrorEditor(editorContainer, filePath: 'main.dart', initialDoc: 'void main() {}\n');
    codeActions = CodeActionsController(
      codeEditor: editor,
      file: 'main.dart',
      getDiagnostics: () => const [],
      onStateChanged: () {},
    );
  });

  tearDown(() => editor.destroy());

  /// Mounts the code actions menu inside the editor shell and returns its root.
  Future<web.HTMLElement> mountCodeActions(ClientTester tester) async {
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
    });
    codeActions
      ..showFloatingPanel = true
      ..panelLeft = 80
      ..panelTop = 100
      ..anchorTop = 100
      ..anchorBottom = 100
      ..codeActions = [
        LSPCodeAction({'title': 'Wrap with Center', 'kind': 'refactor'}.jsify() as JSObject),
        LSPCodeAction({'title': 'Wrap with Container', 'kind': 'refactor'}.jsify() as JSObject),
      ];
    tester.pumpComponent(
      dom.div(classes: 'app-shell', [
        dom.Style(
          styles: [
            ...WorkspaceLayout.styles,
            ...EditorShell.styles,
            ...codemirrorStyles,
            ...CodeActionPanel.styles,
            ...EditorFloatingAction.styles,
            ...ErrorToast.styles,
            ...AppBar.styles,
            ...DropdownMenu.styles,
            ...TaskStatusIndicator.styles,
            ...ContextMenu.styles,
            ...ShortcutsDialog.styles,
            ...ErrorDialog.styles,
            ...CommandPalette.styles,
            ...FileTreeView.styles,
            ...SplitPanelState.styles,
          ],
        ),
        dom.div(classes: 'workspace-layout workspace-layout-small', [
          dom.div(
            classes: 'editor-shell-content',
            styles: dom.Styles(width: 600.px, height: 400.px),
            [
              NodeContainer(editorContainer),
              CodeActionPanel(controller: codeActions),
            ],
          ),
        ]),
      ]),
    );
    await pumpEventQueue();
    return web.document.querySelector('.code-action-floating-panel')! as web.HTMLElement;
  }

  /// Mounts [overlay] in its stacking context so that it covers [rect].
  web.HTMLElement mountOverlay(_Overlay overlay, web.DOMRect rect) {
    web.Element parent = switch (overlay.context) {
      .app => web.document.querySelector('.app-shell')!,
      .workspace => web.document.querySelector('.workspace-layout')!,
      .editorShell => web.document.querySelector('.editor-shell-content')!,
      .codeMirror => editor.view.dom,
      .codeMirrorScroller => editor.view.scrollDOM,
    };
    final elements = [
      for (final segment in overlay.path)
        web.HTMLDivElement()
          ..id = segment.startsWith('#') ? segment.substring(1) : ''
          ..className = segment.startsWith('#') ? '' : segment,
    ];
    for (final element in elements) {
      parent.appendChild(element);
      parent = element;
    }
    addTearDown(() => elements.first.remove());
    final element = elements.last;
    // An unmatched selector would leave the overlay at z-index auto and make
    // every "below" case pass, for example after a class is renamed.
    final zIndex = web.window.getComputedStyle(element).zIndex;
    expect(int.tryParse(zIndex), isNotNull, reason: 'The ${overlay.name} styles must set a z-index, got "$zIndex"');
    // Only the geometry is overridden. The stacking order still comes from the
    // component's stylesheet and the element's place in the DOM. Pointer
    // events are enabled because elementFromPoint skips elements without them,
    // and the test checks the paint order rather than clickability.
    element.style
      ..position = 'fixed'
      ..left = '${rect.left - 4}px'
      ..top = '${rect.top - 4}px'
      ..width = '${rect.width + 8}px'
      ..height = '${rect.height + 8}px'
      ..display = 'block'
      ..pointerEvents = 'auto';
    return element;
  }

  /// Returns the elements the browser hit-tests at the center and inset corners of [rect].
  List<web.Element?> hitTargets(web.DOMRect rect) {
    const inset = 8;
    return [
      (rect.left + rect.width / 2, rect.top + rect.height / 2),
      (rect.left + inset, rect.top + inset),
      (rect.right - inset, rect.top + inset),
      (rect.left + inset, rect.bottom - inset),
      (rect.right - inset, rect.bottom - inset),
    ].map((point) => web.document.elementFromPoint(point.$1, point.$2)).toList();
  }

  for (final overlay in _belowCodeActions) {
    testClient('code actions paint above the ${overlay.name}', (tester) async {
      final menu = await mountCodeActions(tester);
      final rect = menu.getBoundingClientRect();
      mountOverlay(overlay, rect);

      for (final target in hitTargets(rect)) {
        expect(menu.contains(target), isTrue, reason: 'The ${overlay.name} must not obscure code actions');
      }
    });
  }

  for (final overlay in _aboveCodeActions) {
    testClient('the ${overlay.name} paints above code actions', (tester) async {
      final menu = await mountCodeActions(tester);
      final rect = menu.getBoundingClientRect();
      final element = mountOverlay(overlay, rect);

      for (final target in hitTargets(rect)) {
        expect(element.contains(target), isTrue, reason: 'Code actions must not obscure the ${overlay.name}');
      }
    });
  }

  for (var i = 1; i < _appLayerOrder.length; i++) {
    final (lower, upper) = (_appLayerOrder[i - 1], _appLayerOrder[i]);
    testClient('the ${upper.name} paints above the ${lower.name}', (tester) async {
      // The menu only provides the app's DOM and a rect to stack both overlays on.
      final rect = (await mountCodeActions(tester)).getBoundingClientRect();
      // Mount the upper overlay first, so that only z-index can put it on top.
      final element = mountOverlay(upper, rect);
      mountOverlay(lower, rect);

      for (final target in hitTargets(rect)) {
        expect(element.contains(target), isTrue, reason: 'The ${lower.name} must not obscure the ${upper.name}');
      }
    });
  }

  group('large layout', () {
    // The file tree header is the highest layer inside the file tree's context.
    const fileTreeHeader = (
      name: 'file tree header',
      context: _Context.workspace,
      path: ['file-tree-panel', 'file-tree', 'file-tree-header'],
    );

    /// Mounts the app with the file tree as a panel next to the editor shell.
    Future<web.DOMRect> mountLargeLayout(ClientTester tester) async {
      final rect = (await mountCodeActions(tester)).getBoundingClientRect();
      web.document.querySelector('.workspace-layout')!.classList.remove('workspace-layout-small');
      return rect;
    }

    testClient('the file tree paints above code actions', (tester) async {
      final rect = await mountLargeLayout(tester);
      final element = mountOverlay(fileTreeHeader, rect);

      for (final target in hitTargets(rect)) {
        expect(element.contains(target), isTrue, reason: 'File tree menus must extend over the editor');
      }
    });

    testClient('the split panel handle paints above the file tree', (tester) async {
      final rect = await mountLargeLayout(tester);
      // A high layer inside the file tree must stay inside the file tree's context.
      final handle = mountOverlay((name: 'split panel handle', context: .workspace, path: ['drag-handle']), rect);
      mountOverlay(fileTreeHeader, rect);

      for (final target in hitTargets(rect)) {
        expect(handle.contains(target), isTrue, reason: 'File tree layers must not escape the file tree');
      }
    });
  });
}
