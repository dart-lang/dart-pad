// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:codemirror_dart/codemirror_dart.dart' as cm;
import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/app.dart';
import 'package:dartpad_frontend/app_styles.dart';
import 'package:dartpad_frontend/features/editor/codemirror/code_mirror_tab.dart';
import 'package:dartpad_frontend/features/editor/codemirror/codemirror_styles.dart';
import 'package:dartpad_frontend/features/editor/components/code_action_panel.dart';
import 'package:dartpad_frontend/features/editor/components/editor_breadcrumbs.dart';
import 'package:dartpad_frontend/features/editor/components/editor_shell.dart';
import 'package:dartpad_frontend/features/editor/components/editor_stack.dart';
import 'package:dartpad_frontend/features/editor/components/editor_tab_bar.dart';
import 'package:dartpad_frontend/features/filetree/file_tree_models.dart';
import 'package:dartpad_frontend/features/filetree/file_tree_view.dart';
import 'package:dartpad_frontend/features/shared/components/context_menu.dart';
import 'package:dartpad_frontend/features/shared/components/dropdown_menu.dart';
import 'package:dartpad_frontend/features/shared/components/icon_button.dart';
import 'package:dartpad_frontend/features/shared/components/shortcuts_dialog.dart';
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/panel_layout_controller.dart';
import 'package:dartpad_frontend/features/shared/workspace_mode.dart';
import 'package:dartpad_frontend/features/workspace/workspace_layout.dart';
import 'package:jaspr/dom.dart' as dom;
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

const _sampleSource = '''
final broken = 4;
void main() {
  final a = 1;
  final b = 2;
  final c = 3;
  print(a + b + c + broken);
}
''';

const _diagnosticMessage = 'Integration test diagnostic tooltip';
const _codeActionTitle = 'Wrap with Center';
const _contextMenuLabel = 'Go to definition';

final class _FakeWorkspace implements WorkspaceResourceApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

typedef _Rect = ({double left, double top, double right, double bottom});

String _describeRect(web.DOMRect r) =>
    'DOMRect(l=${r.left.toStringAsFixed(1)}, t=${r.top.toStringAsFixed(1)}, '
    'r=${r.right.toStringAsFixed(1)}, b=${r.bottom.toStringAsFixed(1)})';

_Rect _overlap(web.DOMRect first, web.DOMRect second) {
  final left = math.max(first.left, second.left);
  final top = math.max(first.top, second.top);
  final right = math.min(first.right, second.right);
  final bottom = math.min(first.bottom, second.bottom);
  expect(
    right - left,
    greaterThan(0),
    reason: 'Expected horizontal overlap between ${_describeRect(first)} and ${_describeRect(second)}',
  );
  expect(
    bottom - top,
    greaterThan(0),
    reason: 'Expected vertical overlap between ${_describeRect(first)} and ${_describeRect(second)}',
  );
  return (left: left, top: top, right: right, bottom: bottom);
}

List<(double, double)> _samplePoints(_Rect rect) {
  final width = rect.right - rect.left;
  final height = rect.bottom - rect.top;
  final dx = width > 12 ? 4.0 : width / 4;
  final dy = height > 12 ? 4.0 : height / 4;
  return [
    (rect.left + width / 2, rect.top + height / 2),
    (rect.left + dx, rect.top + dy),
    (rect.right - dx, rect.top + dy),
    (rect.left + dx, rect.bottom - dy),
    (rect.right - dx, rect.bottom - dy),
  ];
}

void _expectPaintsAbove(
  web.Element upper,
  web.Element lower, {
  required String reason,
}) {
  final overlap = _overlap(upper.getBoundingClientRect(), lower.getBoundingClientRect());
  for (final (x, y) in _samplePoints(overlap)) {
    final target = web.document.elementFromPoint(x, y);
    expect(
      upper.contains(target),
      isTrue,
      reason: '$reason (hit ${target?.tagName} at ($x, $y))',
    );
  }
}

web.HTMLElement _findByExactText(web.Element root, String selector, String text) {
  final nodes = root.querySelectorAll(selector);
  for (var i = 0; i < nodes.length; i++) {
    final element = nodes.item(i)! as web.HTMLElement;
    if (element.textContent?.trim() == text) {
      return element;
    }
  }
  fail('No element matching "$selector" with text "$text"');
}

web.HTMLElement _fixedAncestor(web.HTMLElement element) {
  web.HTMLElement? current = element;
  while (current != null) {
    if (web.window.getComputedStyle(current).position == 'fixed') {
      return current;
    }
    current = current.parentElement as web.HTMLElement?;
  }
  fail('No fixed-positioned ancestor found for ${element.tagName}');
}

/// Real-component harness mounting [WorkspaceLayout], [FileTreeView],
/// [EditorShell] (with a live [CodeMirrorEditor] and [CodeActionPanel]),
/// [ContextMenu], and [ShortcutsDialog].
final class _StackingHarness {
  _StackingHarness._({
    required this.tab,
    required this.codeActions,
    required this.codeActionsChanged,
    required this.contextMenu,
    required this.panels,
    required this.showShortcuts,
  });

  final SystemCodeMirrorTab tab;
  final CodeActionsController codeActions;
  final ValueNotifier<int> codeActionsChanged;
  final ContextMenuController contextMenu;
  final PanelLayoutController panels;
  final ValueNotifier<bool> showShortcuts;

  CodeMirrorEditor get editor => tab.editor;

  static Future<_StackingHarness> mount(
    ClientTester tester, {
    bool isSmallScreen = false,
    bool collapseFileTree = false,
  }) async {
    final workspace = _FakeWorkspace();
    final tab = SystemCodeMirrorTab(
      uri: Uri.parse('file:///lib/main.dart'),
      content: _sampleSource,
    );
    final codeActionsChanged = ValueNotifier<int>(0);
    final codeActions = CodeActionsController(
      codeEditor: tab.editor,
      file: tab.path,
      getDiagnostics: () => const [],
      onStateChanged: () => codeActionsChanged.value++,
    );
    final contextMenu = ContextMenuController();
    final panels = PanelLayoutController(
      mode: WorkspaceMode.standalone,
      isSmallScreen: isSmallScreen,
    );
    if (collapseFileTree && !isSmallScreen) {
      panels.updateFileTree(const LeftCollapsed(185));
    }
    final showShortcuts = ValueNotifier<bool>(false);

    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      tab.dispose();
      contextMenu.dispose();
      panels.dispose();
      codeActionsChanged.dispose();
      showShortcuts.dispose();
    });

    final fileTreeState = FileTreeState(
      root: FileTreeFolderNode(
        WorkspaceFolder(workspace: workspace, path: ''),
        children: [
          FileTreeFolderNode(
            WorkspaceFolder(workspace: workspace, path: 'lib'),
            children: [
              for (var i = 0; i < 30; i++)
                FileTreeFileNode(
                  WorkspaceFile(workspace: workspace, path: 'lib/file${i.toString().padLeft(2, '0')}.dart'),
                  openable: true,
                ),
            ],
          ),
        ],
      ),
      activeFile: 'lib/file00.dart',
      operationError: null,
      busy: false,
      dirtyEntries: const {},
      focusedPath: 'lib',
    );

    final fileTreeActions = FileTreeActions(
      createFile: (_, _) async => FileActionResult.opened,
      addFile: (_, _, _, _) async => FileActionResult.opened,
      createFolder: (_, _) async {},
      renameFile: (_, _) async {},
      renameFolder: (_, _) async {},
      deleteFile: (_) async {},
      deleteFolder: (_) async {},
      moveEntry: (_, _) async {},
      openWorkspaceFile: (_) async {},
      clearOperationError: () {},
      focusPath: (_) {},
    );

    tester.pumpComponent(
      dom.div(
        styles: dom.Styles(
          display: .flex,
          width: 900.px,
          height: 600.px,
          flexDirection: .column,
        ),
        [
          dom.Style(
            styles: [
              ...appStyles,
              ...App.styles,
              ...WorkspaceLayout.styles,
              ...EditorShell.styles,
              ...EditorStack.styles,
              ...EditorTabBar.styles,
              ...EditorBreadcrumbs.styles,
              ...codemirrorStyles,
              ...CodeActionPanel.styles,
              ...FileTreeView.styles,
              ...DropdownMenu.styles,
              ...IconButton.styles,
              ...SplitPanelState.styles,
              ...ContextMenu.styles,
              ...ShortcutsDialog.styles,
            ],
          ),
          dom.div(
            styles: const dom.Styles(
              display: .flex,
              minWidth: .zero,
              minHeight: .zero,
              flex: dom.Flex(grow: 1, basis: .zero),
            ),
            [
              WorkspaceLayout(
                fileTree: FileTreeView(
                  state: fileTreeState,
                  actions: fileTreeActions,
                ),
                editor: EditorShell(
                  openTabs: [tab],
                  activeFile: tab.path,
                  editorOverlay: ListenableBuilder(
                    listenable: codeActionsChanged,
                    builder: (_) => Component.fragment([
                      if (codeActions.showFloatingPanel) CodeActionPanel(controller: codeActions),
                    ]),
                  ),
                  onSwitchFile: (_) {},
                  onCloseFile: (_, {bool discardChanges = false}) => false,
                  bottomPanel: const dom.div([]),
                  contextMenu: contextMenu,
                  panelController: panels,
                ),
                preview: const dom.div([]),
                panels: panels,
                showOutput: false,
              ),
            ],
          ),
          ListenableBuilder(
            listenable: contextMenu,
            builder: (_) => ContextMenu(
              x: contextMenu.x,
              y: contextMenu.y,
              items: contextMenu.items,
              isOpen: contextMenu.isOpen,
              onClose: contextMenu.hide,
            ),
          ),
          ValueListenableBuilder<bool>(
            listenable: showShortcuts,
            builder: (_, open) => Component.fragment([
              if (open) ShortcutsDialog(onClose: () => showShortcuts.value = false),
            ]),
          ),
        ],
      ),
    );

    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);
    tab.onActivate();
    await Future<void>.delayed(Duration.zero);

    return _StackingHarness._(
      tab: tab,
      codeActions: codeActions,
      codeActionsChanged: codeActionsChanged,
      contextMenu: contextMenu,
      panels: panels,
      showShortcuts: showShortcuts,
    );
  }

  /// Shows the real [CodeActionPanel] anchored at ([left], [top]) and returns its root element.
  Future<web.HTMLElement> openCodeActions({required double left, required double top}) async {
    codeActions
      ..showFloatingPanel = true
      ..panelLeft = left
      ..panelTop = top
      ..anchorTop = top
      ..anchorBottom = top
      ..codeActions = [
        cm.LSPCodeAction({'title': _codeActionTitle, 'kind': 'refactor'}.jsify() as JSObject),
        cm.LSPCodeAction({'title': 'Wrap with Container', 'kind': 'refactor'}.jsify() as JSObject),
      ];
    codeActionsChanged.value++;
    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);
    final actionButton = _findByExactText(web.document.body!, 'button', _codeActionTitle);
    return _fixedAncestor(actionButton);
  }

  /// Dispatches a real diagnostic and hovers over it so CodeMirror renders its own tooltip.
  Future<web.HTMLElement> openCodeMirrorDiagnosticTooltip() async {
    final pos = _sampleSource.indexOf('broken');
    editor.view.dispatch(
      cm.setDiagnostics(
        editor.view.state,
        [
          cm.CMDiagnostic(
            {
                  'from': pos,
                  'to': pos + 'broken'.length,
                  'severity': 'error',
                  'message': _diagnosticMessage,
                }.jsify()
                as JSObject,
          ),
        ].toJS,
      ),
    );
    await pumpEventQueue();

    final coords = editor.view.coordsAtPos(pos + 2)!;
    editor.view.contentDOM.dispatchEvent(
      web.MouseEvent(
        'mousemove',
        web.MouseEventInit(
          bubbles: true,
          clientX: ((coords.left + coords.right) / 2).round(),
          clientY: ((coords.top + coords.bottom) / 2).round(),
        ),
      ),
    );

    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (DateTime.now().isBefore(deadline)) {
      final tooltip = _findTooltipWithText(editor.view.dom, _diagnosticMessage);
      if (tooltip != null) {
        final rect = tooltip.getBoundingClientRect();
        // CodeMirror initially renders tooltips offscreen (e.g. top: -10000px)
        // while measuring them; wait until it places the tooltip in the viewport.
        if (rect.width > 0 && rect.height > 0 && rect.top >= 0 && rect.left >= 0) {
          return tooltip;
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    fail('Timed out waiting for CodeMirror diagnostic tooltip to appear');
  }

  web.HTMLElement? _findTooltipWithText(web.HTMLElement root, String text) {
    final candidates = root.querySelectorAll('div');
    for (var i = 0; i < candidates.length; i++) {
      final el = candidates.item(i)! as web.HTMLElement;
      if (el.contains(editor.view.contentDOM)) {
        continue;
      }
      if ((el.textContent ?? '').contains(text)) {
        final position = web.window.getComputedStyle(el).position;
        if (position == 'absolute' || position == 'fixed') {
          return el;
        }
      }
    }
    return null;
  }

  /// Returns CodeMirror's real gutter container inside the editor scroller.
  web.HTMLElement findCodeMirrorGutter() {
    final children = editor.view.scrollDOM.children;
    for (var i = 0; i < children.length; i++) {
      final child = children.item(i)! as web.HTMLElement;
      if (child != editor.view.contentDOM && (child.textContent ?? '').contains('1')) {
        return child;
      }
    }
    fail('Could not locate CodeMirror gutter inside scrollDOM');
  }

  /// Returns the real [FileTreeView] `<aside>` element.
  web.HTMLElement findFileTree() => web.document.querySelector('aside')! as web.HTMLElement;

  /// Returns the real file tree header containing "Explorer".
  web.HTMLElement findFileTreeHeader() {
    final aside = findFileTree();
    final title = _findByExactText(aside, 'span', 'Explorer');
    return title.parentElement! as web.HTMLElement;
  }

  /// Returns the real horizontal [SplitPanel] drag handle adjacent to the file tree.
  web.HTMLElement findFileTreeSplitHandle() {
    final fileTreePanel = findFileTree().parentElement!;
    web.Element? sibling = fileTreePanel.nextElementSibling;
    while (sibling != null) {
      if (web.window.getComputedStyle(sibling).cursor == 'col-resize') {
        return sibling as web.HTMLElement;
      }
      sibling = sibling.nextElementSibling;
    }
    fail('Could not locate SplitPanel drag handle next to file tree');
  }
}

/// Cross-context stacking integration tests using real components and browser hit-testing.
///
/// Unlike same-context z-index comparisons (covered in `z_layers_test.dart`),
/// these cases depend on stacking context boundaries, CodeMirror's own bundled
/// styles, or CSS `calc()` sticky stacking and can only be verified by rendering
/// real components in Chrome.
void main() {
  setUpAll(() async {
    final script = web.HTMLScriptElement()..src = 'packages/codemirror_dart/assets/codemirror-dart.bundle.min.js';
    final loaded = web.EventStreamProviders.loadEvent.forTarget(script).first;
    web.document.head!.appendChild(script);
    await loaded;
  });

  testClient('CodeMirror tooltip renders below code actions', (tester) async {
    final harness = await _StackingHarness.mount(tester, collapseFileTree: true);
    final initialTooltip = await harness.openCodeMirrorDiagnosticTooltip();
    final tooltipRect = initialTooltip.getBoundingClientRect();

    final codeActionsPanel = await harness.openCodeActions(
      left: tooltipRect.left,
      top: tooltipRect.top,
    );

    // Focusing the code actions panel can dismiss CodeMirror's hover tooltip;
    // re-hovering ensures both overlays are live and overlapping simultaneously.
    final tooltip = initialTooltip.isConnected && initialTooltip.getBoundingClientRect().width > 0
        ? initialTooltip
        : await harness.openCodeMirrorDiagnosticTooltip();

    _expectPaintsAbove(
      codeActionsPanel,
      tooltip,
      reason: 'Code actions menu must paint above CodeMirror tooltips',
    );
  });

  testClient('CodeMirror gutters render below code actions', (tester) async {
    final harness = await _StackingHarness.mount(tester, collapseFileTree: true);
    final gutter = harness.findCodeMirrorGutter();
    final gutterRect = gutter.getBoundingClientRect();

    final codeActionsPanel = await harness.openCodeActions(
      left: gutterRect.left,
      top: gutterRect.top + 16,
    );

    _expectPaintsAbove(
      codeActionsPanel,
      gutter,
      reason: 'Code actions menu must paint above CodeMirror gutters',
    );
  });

  testClient('context menu renders above CodeMirror tooltip', (tester) async {
    final harness = await _StackingHarness.mount(tester, collapseFileTree: true);
    final tooltip = await harness.openCodeMirrorDiagnosticTooltip();
    final tooltipRect = tooltip.getBoundingClientRect();

    harness.contextMenu.show(
      tooltipRect.left,
      tooltipRect.top,
      [
        ContextMenuItem(label: _contextMenuLabel, onPressed: () {}),
        ContextMenuItem(label: 'Format document', onPressed: () {}),
      ],
    );
    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);
    await pumpEventQueue();

    final menuItem = _findByExactText(web.document.body!, '[role="menuitem"]', _contextMenuLabel);
    final menu = menuItem.closest('[role="menu"]')! as web.HTMLElement;
    _expectPaintsAbove(
      menu,
      tooltip,
      reason: 'App-level context menu must paint above CodeMirror tooltips despite a lower raw z-index',
    );
  });

  testClient('shortcuts dialog renders above code actions', (tester) async {
    final harness = await _StackingHarness.mount(tester);
    final editorRect = harness.editor.view.dom.getBoundingClientRect();
    final codeActionsPanel = await harness.openCodeActions(
      left: editorRect.left + 40,
      top: editorRect.top + 40,
    );

    harness.showShortcuts.value = true;
    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);

    final dialog = web.document.querySelector('[role="dialog"][aria-modal="true"]')! as web.HTMLElement;
    _expectPaintsAbove(
      dialog,
      codeActionsPanel,
      reason: 'Modal shortcuts dialog must paint above the editor shell code actions menu',
    );
  });

  testClient('small-screen file tree drawer renders above code actions', (tester) async {
    final harness = await _StackingHarness.mount(tester, isSmallScreen: true);
    harness.panels.toggleFileTree();
    await pumpEventQueue();
    await Future<void>.delayed(Duration.zero);

    final drawer = harness.findFileTree();
    final drawerRect = drawer.getBoundingClientRect();
    final codeActionsPanel = await harness.openCodeActions(
      left: drawerRect.left + 20,
      top: drawerRect.top + 60,
    );

    _expectPaintsAbove(
      drawer,
      codeActionsPanel,
      reason: 'Small-screen file tree drawer must paint above code actions trapped inside the editor shell',
    );
  });

  testClient('file tree header renders above code actions in large layout', (tester) async {
    final harness = await _StackingHarness.mount(tester, isSmallScreen: false);
    final header = harness.findFileTreeHeader();
    final headerRect = header.getBoundingClientRect();

    final codeActionsPanel = await harness.openCodeActions(
      left: headerRect.left + 8,
      top: headerRect.top + 8,
    );

    _expectPaintsAbove(
      header,
      codeActionsPanel,
      reason: 'File tree must paint above code actions so its menus can extend over the editor',
    );
  });

  testClient('split panel handle renders above file tree internals', (tester) async {
    final harness = await _StackingHarness.mount(tester, isSmallScreen: false);
    final header = harness.findFileTreeHeader();
    final handle = harness.findFileTreeSplitHandle();

    _expectPaintsAbove(
      handle,
      header,
      reason: 'Split panel handle must paint above file tree internal layers trapped in the file tree context',
    );
  });

  testClient('file tree inline input renders above sticky folders', (tester) async {
    final harness = await _StackingHarness.mount(tester, isSmallScreen: false);
    final fileTree = harness.findFileTree();
    final treeList = fileTree.querySelector('[role="tree"]')! as web.HTMLElement;
    final libFolder = fileTree.querySelector('[title="lib"]')! as web.HTMLElement;

    // Select a file inside `lib` so "New File" creates the inline input as a child of `lib`.
    (fileTree.querySelector('[title="lib/file00.dart"]')! as web.HTMLElement).click();
    await pumpEventQueue();

    // Open the real "New File" inline input inside the `lib` folder.
    (fileTree.querySelector('button[aria-label="New file or folder"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();
    _findByExactText(fileTree, 'button', 'New File').click();
    await pumpEventQueue();

    final inlineInput = web.document.activeElement! as web.HTMLInputElement;
    expect(inlineInput.tagName, 'INPUT');
    // Walk up from `<input>` -> input container -> input row -> input wrapper (`ZLayers.fileTreeInput`).
    final inputWrapper = inlineInput.parentElement!.parentElement!.parentElement!;
    expect(
      inputWrapper.getBoundingClientRect().width,
      greaterThan(0),
      reason:
          'Input wrapper should be visible (input=${_describeRect(inlineInput.getBoundingClientRect())}, '
          'wrapper=${inputWrapper.tagName} hidden=${inputWrapper.hasAttribute('hidden')})',
    );

    // Scroll past `lib` so the sticky `lib` folder pins at the top of the tree
    // and the inline input slides halfway into its vertical band.
    final scrollDelta = libFolder.getBoundingClientRect().top - treeList.getBoundingClientRect().top + 12;
    treeList.scrollTop += scrollDelta;

    _expectPaintsAbove(
      inputWrapper,
      libFolder,
      reason: 'File tree inline input must paint above sticky parent folders',
    );
  });
}
