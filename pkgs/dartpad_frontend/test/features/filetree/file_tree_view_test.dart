// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/app_styles.dart';
import 'package:dartpad_frontend/features/editor/components/editor_shell.dart';
import 'package:dartpad_frontend/features/filetree/file_tree_models.dart';
import 'package:dartpad_frontend/features/filetree/file_tree_view.dart';
import 'package:dartpad_frontend/features/shared/components/context_menu.dart';
import 'package:dartpad_frontend/features/shared/components/icon_button.dart';
import 'package:dartpad_frontend/features/shared/components/shortcut_definitions.dart';
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/panel_layout_controller.dart';
import 'package:dartpad_frontend/features/shared/workspace_mode.dart';
import 'package:dartpad_frontend/features/workspace/workspace_layout.dart';
import 'package:jaspr/dom.dart' hide path;
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

import '../../split_panel_fixture.dart';

final class _Workspace implements WorkspaceResourceApi {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Exercises the client-side file-tree rendering and interactions.
void main() {
  late WorkspaceResourceApi workspace;

  setUp(() {
    workspace = _Workspace();
  });

  testClient('renders file metadata and header title as Explorer', (tester) {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace, openable: false),
        actions: _actions(),
      ),
    );

    final title = web.document.querySelector('.file-tree-title')!;
    expect(title.textContent, 'Explorer');

    final file = web.document.querySelector('.file-tree-item.file')!;
    expect(file.getAttribute('aria-disabled'), 'true');
    expect(file.classList.contains('binary'), isTrue);

    // Row hover action buttons and top toolbar are removed.
    expect(web.document.querySelector('.file-tree-actions'), isNull);
    expect(web.document.querySelector('.file-tree-toolbar'), isNull);
  });

  testClient('handles reported open failures from clicks and keyboard activation', (tester) async {
    var attempts = 0;
    var opened = 0;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(
          openWorkspaceFile: (_) async {
            attempts++;
            throw StateError('reported load failure');
          },
        ),
        onFileOpened: () => opened++,
      ),
    );

    final file = web.document.querySelector('.file-tree-item.file')!;
    file.dispatchEvent(web.MouseEvent('click', web.MouseEventInit(bubbles: true)));
    await pumpEventQueue();
    file.dispatchEvent(
      web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Enter', bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();
    expect(attempts, 2);
    expect(opened, 0);
  });

  testClient('renders add button in header with foldable dropdown menu', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    expect(addButton, isNotNull);
    expect(addButton!.getAttribute('aria-label'), 'New file or folder');
    expect(web.document.querySelector('.dropdown-menu-panel'), isNull);

    addButton.click();
    await pumpEventQueue();

    final panel = web.document.querySelector('.dropdown-menu-panel');
    expect(panel, isNotNull);

    final menuItems = web.document.querySelectorAll('.dropdown-menu-item');
    expect(menuItems.length, 3);
    expect(menuItems.item(0)!.textContent, 'New File');
    expect(menuItems.item(1)!.textContent, 'New Folder');
    expect(menuItems.item(2)!.textContent, 'Add from Device…');
  });

  testClient('renders a hidden file input that accepts any file type', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    final input = web.document.querySelector('.file-tree-file-input') as web.HTMLInputElement?;
    expect(input, isNotNull);
    expect(input!.type, 'file');
    expect(input.hasAttribute('hidden'), isTrue);
    expect(input.accept, isEmpty);
  });

  testClient('clicking "Add from Device…" opens the file picker', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    var pickerOpened = 0;
    final input = web.document.querySelector('.file-tree-file-input') as web.HTMLInputElement;
    input.addEventListener(
      'click',
      ((web.Event event) {
        event.preventDefault();
        pickerOpened++;
      }).toJS,
    );

    (web.document.querySelector('.file-tree-add-button') as web.HTMLButtonElement).click();
    await pumpEventQueue();
    final addFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(2) as web.HTMLButtonElement;
    expect(addFileButton.textContent, 'Add from Device…');
    addFileButton.click();
    await pumpEventQueue();

    expect(pickerOpened, 1);
  });

  testClient('passes the picked file to addFile in the target folder', (tester) async {
    final calls = <(String, String, int, List<int>)>[];
    var opened = 0;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(
          addFile: (parentPath, name, size, readBytes) async {
            calls.add((parentPath, name, size, await readBytes()));
            return FileActionResult.opened;
          },
        ),
        onFileOpened: () => opened++,
      ),
    );

    final input = await _pickFile('logo.png', [1, 2, 3]);

    expect(calls, hasLength(1));
    expect(calls.single.$1, '');
    expect(calls.single.$2, 'logo.png');
    expect(calls.single.$3, 3);
    expect(calls.single.$4, [1, 2, 3]);
    expect(opened, 1);
    expect(input.value, isEmpty);
  });

  for (final result in [FileActionResult.added, FileActionResult.failed]) {
    testClient('does not report an opened file when addFile returns ${result.name}', (tester) async {
      var opened = 0;
      tester.pumpComponent(
        FileTreeView(
          state: _state(workspace),
          actions: _actions(addFile: (_, _, _, _) async => result),
          onFileOpened: () => opened++,
        ),
      );

      await _pickFile('font.ttf', [1, 2, 3]);

      expect(opened, 0);
    });
  }

  testClient('keeps the selected folder when addFile fails', (tester) async {
    final parents = <String>[];
    tester.pumpComponent(
      FileTreeView(
        state: _libState(workspace),
        actions: _actions(
          addFile: (parentPath, _, _, _) async {
            parents.add(parentPath);
            return FileActionResult.failed;
          },
        ),
      ),
    );

    _libRow().click();
    await pumpEventQueue();
    expect(_libRow().classList.contains('selected'), isTrue);

    await _pickFile('big.bin', [1, 2, 3]);
    expect(_libRow().classList.contains('selected'), isTrue);

    await _pickFile('small.txt', [1]);
    expect(parents, ['lib', 'lib']);
  });

  for (final result in [FileActionResult.added, FileActionResult.opened]) {
    testClient('selects the new file row when addFile returns ${result.name}', (tester) async {
      final tree = ValueNotifier(_libState(workspace));
      addTearDown(() async {
        tester.binding.detachRootComponent();
        await pumpEventQueue();
        tree.dispose();
      });
      final parents = <String>[];
      final added = <String>[];
      tester.pumpComponent(
        ListenableBuilder(
          listenable: tree,
          builder: (_) => FileTreeView(
            state: tree.value,
            actions: _actions(
              addFile: (parentPath, name, _, _) async {
                parents.add(parentPath);
                final path = joinWorkspacePath(parentPath, name);
                added.add(path);
                // Opening a tab changes the active file, which clears the
                // selection in didUpdateComponent before addFile returns.
                tree.value = _libState(
                  workspace,
                  extraLibFiles: added,
                  activeFile: result == FileActionResult.opened ? path : '',
                );
                return result;
              },
            ),
          ),
        ),
      );

      // The first click collapses the initially expanded lib folder; the
      // second expands it again so the new row is visible. Both select lib.
      _libRow().click();
      await pumpEventQueue();
      _libRow().click();
      await pumpEventQueue();
      expect(_libRow().getAttribute('aria-expanded'), 'true');

      await _pickFile('notes.txt', [1]);

      final newRow = web.document.querySelector('.file-tree-item.file[title="lib/notes.txt"]')!;
      expect(newRow.classList.contains('selected'), isTrue);
      expect(_libRow().classList.contains('selected'), isFalse);

      await _pickFile('more.txt', [1]);
      expect(parents, ['lib', 'lib']);
    });
  }

  for (final result in FileActionResult.values) {
    testClient('reports an opened file from createFile only if it returns opened (${result.name})', (tester) async {
      var opened = 0;
      tester.pumpComponent(
        FileTreeView(
          state: _state(workspace),
          actions: _actions(createFileResult: result),
          onFileOpened: () => opened++,
        ),
      );

      await _createViaHeaderMenu(itemIndex: 0, name: 'logo.ttf');

      expect(opened, result == FileActionResult.opened ? 1 : 0);
    });
  }

  testClient('clicking "New File" in dropdown menu triggers file creation input', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    expect(newFileButton.textContent, 'New File');

    newFileButton.click();
    final focusedInput = web.document.activeElement;
    expect(focusedInput?.tagName, 'INPUT');
    expect(focusedInput?.closest('.file-tree-folder-children'), isNull);
    await pumpEventQueue();

    expect(web.document.querySelector('.dropdown-menu-panel'), isNull);
    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);
    expect(web.document.activeElement, focusedInput);
    expect(input, focusedInput);
    expect(input!.placeholder, 'file');
  });

  testClient('clicking "New Folder" in dropdown menu triggers folder creation input', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFolderButton = web.document.querySelectorAll('.dropdown-menu-item').item(1) as web.HTMLButtonElement;
    expect(newFolderButton.textContent, 'New Folder');

    newFolderButton.click();
    final focusedInput = web.document.activeElement;
    expect(focusedInput?.tagName, 'INPUT');
    expect(focusedInput?.closest('.file-tree-folder-children'), isNull);
    await pumpEventQueue();

    expect(web.document.querySelector('.dropdown-menu-panel'), isNull);
    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);
    expect(web.document.activeElement, focusedInput);
    expect(input, focusedInput);
    expect(input!.placeholder, 'folder');
  });

  testClient('creation input only has an error border when validation fails', (tester) async {
    const errorColor = 'rgb(244, 67, 54)';
    tester.pumpComponent(
      div(styles: const Styles(raw: {'--error': errorColor}), [
        Style(styles: FileTreeView.styles),
        FileTreeView(state: _state(workspace), actions: _actions()),
      ]),
    );

    (web.document.querySelector('.file-tree-add-button') as web.HTMLButtonElement).click();
    await pumpEventQueue();
    (web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement).click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement;
    expect(web.window.getComputedStyle(input).borderTopColor, isNot(errorColor));

    input.dispatchEvent(
      web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Enter', bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();
    expect(web.window.getComputedStyle(input).borderTopColor, errorColor);
  });

  testClient('header "New File" creates the file in the root when nothing is selected', (tester) async {
    final created = <(String, String)>[];
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(createFile: (parent, name) async => created.add((parent, name))),
      ),
    );

    await _createViaHeaderMenu(itemIndex: 0, name: 'main.dart');

    expect(created, [('', 'main.dart')]);
  });

  testClient('reopening creation starts with an empty input', (tester) async {
    tester.pumpComponent(FileTreeView(state: _state(workspace), actions: _actions()));

    await _createViaHeaderMenu(itemIndex: 0, name: 'first.dart');
    (web.document.querySelector('.file-tree-add-button') as web.HTMLButtonElement).click();
    await pumpEventQueue();
    (web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement).click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement;
    expect(input.value, isEmpty);
    expect(web.document.activeElement, input);
  });

  for (final (index, kind) in [(0, 'file'), (1, 'folder')]) {
    testClient('focuses a new $kind in a collapsed selected folder during the menu click', (tester) async {
      tester.pumpComponent(
        FileTreeView(state: _stateWithFolder(workspace), actions: _actions()),
      );

      final folder = web.document.querySelector('.file-tree-item.folder') as web.HTMLElement;
      folder.click();
      await pumpEventQueue();
      folder.click();
      await pumpEventQueue();
      expect(folder.getAttribute('aria-expanded'), 'false');

      (web.document.querySelector('.file-tree-add-button') as web.HTMLButtonElement).click();
      await pumpEventQueue();
      (web.document.querySelectorAll('.dropdown-menu-item').item(index) as web.HTMLButtonElement).click();

      final focusedInput = web.document.activeElement;
      expect(focusedInput?.tagName, 'INPUT');
      expect(
        focusedInput?.closest('.file-tree-folder-children'),
        folder.closest('.file-tree-folder')?.querySelector('.file-tree-folder-children'),
      );
      await pumpEventQueue();
      expect(web.document.querySelector('.file-tree-folder-children .file-tree-input'), focusedInput);
      expect(web.document.activeElement, focusedInput);
      expect(focusedInput?.closest('.file-tree-item')?.querySelector('.$kind-icon'), isNotNull);
    });
  }

  testClient('focuses a new file when choosing a folder context menu action', (tester) async {
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(state: _stateWithFolder(workspace), actions: _actions(), contextMenu: contextMenu),
    );

    (web.document.querySelector('.file-tree-item.folder') as web.HTMLElement).dispatchEvent(
      web.MouseEvent('contextmenu', web.MouseEventInit(bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();
    expect(_folderRow('src').getAttribute('aria-expanded'), 'false');
    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'New file').onPressed();
    final focusedInput = web.document.activeElement;
    expect(focusedInput?.tagName, 'INPUT');
    expect(focusedInput?.closest('.file-tree-folder-children'), isNotNull);
    await pumpEventQueue();
    expect(web.document.querySelector('.file-tree-folder-children .file-tree-input'), focusedInput);
    expect(web.document.activeElement, focusedInput);
    expect(_folderRow('src').getAttribute('aria-expanded'), 'true');
  });

  testClient('header "New File" creates the file in the selected folder', (tester) async {
    final created = <(String, String)>[];
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(createFile: (parent, name) async => created.add((parent, name))),
      ),
    );

    (web.document.querySelector('.file-tree-item.folder') as web.HTMLElement).click();
    await pumpEventQueue();

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement;
    addButton.click();
    await pumpEventQueue();
    (web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement).click();
    await pumpEventQueue();

    // The input is rendered inside the selected folder, not at the tree root.
    expect(web.document.querySelector('.file-tree-folder-children .file-tree-input'), isNotNull);

    await _confirmCreationInput('widget.dart');

    expect(created, [('src', 'widget.dart')]);
  });

  testClient('header "New Folder" creates the folder next to the selected file', (tester) async {
    final created = <(String, String)>[];
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(createFolder: (parent, name) async => created.add((parent, name))),
      ),
    );

    // Expand 'src' and select the file inside it.
    (web.document.querySelector('.file-tree-item.folder') as web.HTMLElement).click();
    await pumpEventQueue();
    (web.document.querySelector('.file-tree-item.file') as web.HTMLElement).click();
    await pumpEventQueue();

    await _createViaHeaderMenu(itemIndex: 1, name: 'models');

    expect(created, [('src', 'models')]);
  });

  testClient('tree background context menu creates in the root while a folder is selected', (tester) async {
    final created = <(String, String)>[];
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(createFile: (parent, name) async => created.add((parent, name))),
        contextMenu: contextMenu,
      ),
    );

    (web.document.querySelector('.file-tree-item.folder') as web.HTMLElement).click();
    await pumpEventQueue();

    (web.document.querySelector('.file-tree-list') as web.HTMLElement).dispatchEvent(
      web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(clientX: 50, clientY: 50, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();

    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'New file').onPressed();
    await pumpEventQueue();

    await _confirmCreationInput('notes.md');

    expect(created, [('', 'notes.md')]);
  });

  testClient('add button is disabled when state is busy', (tester) {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace, busy: true),
        actions: _actions(),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    expect(addButton, isNotNull);
    expect(addButton!.getAttribute('disabled'), isNotNull);
  });

  testClient('does not render collapse button in header when not in a collapsible SplitPanel', (tester) {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    expect(web.document.querySelector('.file-tree-collapse-button'), isNull);
  });

  testClient('renders collapse button and collapses into rail when hosted in collapsible SplitPanel', (tester) async {
    tester.pumpComponent(
      withSplitOwner(
        tester,
        const Split(0.5),
        (state, onChanged) => SplitPanel(
          state: state,
          onStateChanged: onChanged,
          canCollapseLeft: true,
          left: FileTreeView(
            state: _state(workspace),
            actions: _actions(),
          ),
          right: const div([]),
        ),
      ),
    );

    final collapseButton =
        web.document.querySelector('.file-tree-header .file-tree-collapse-button') as web.HTMLButtonElement?;
    expect(collapseButton, isNotNull);
    expect(collapseButton!.getAttribute('aria-label'), 'Hide file tree');

    collapseButton.click();
    await pumpEventQueue();

    expect(web.document.querySelector('.file-tree'), isNull);
    final railButton = web.document.querySelector('.file-tree-rail button') as web.HTMLButtonElement?;
    expect(railButton, isNotNull);
    expect(railButton!.getAttribute('aria-label'), 'Show file tree');

    railButton.click();
    await pumpEventQueue();

    expect(web.document.querySelector('.file-tree'), isNotNull);
    expect(web.document.querySelector('.file-tree-rail'), isNull);
  });

  testClient('collapsed desktop file tree rail fills the editor shell height', (tester) async {
    final panels = PanelLayoutController(mode: WorkspaceMode.standalone);
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      panels.dispose();
    });
    tester.pumpComponent(
      div([
        Style(styles: [...WorkspaceLayout.styles, ...EditorShell.styles, ...FileTreeView.styles]),
        div(
          styles: Styles(width: 1000.px, height: 600.px),
          [
            WorkspaceLayout(
              fileTree: FileTreeView(state: _state(workspace), actions: _actions()),
              panels: panels,
              showOutput: false,
              preview: const div([]),
              editor: EditorShell(
                openTabs: const [],
                activeFile: '',
                editorOverlay: const div([]),
                onSwitchFile: (_) {},
                onCloseFile: (_, {bool discardChanges = false}) => true,
                bottomPanel: const div([]),
                panelController: panels,
              ),
            ),
          ],
        ),
      ]),
    );

    (web.document.querySelector('.file-tree-collapse-button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    final shell = web.document.querySelector('.editor-shell')!.getBoundingClientRect();
    final rail = web.document.querySelector('.file-tree-rail')!.getBoundingClientRect();
    expect(rail.top, shell.top);
    expect(rail.bottom, shell.bottom);
    expect(rail.height, 600);

    (web.document.querySelector('.file-tree-rail button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();
    expect(web.document.querySelector('.file-tree-rail'), isNull);
    expect(web.document.querySelector('.file-tree')!.getBoundingClientRect().height, 600);
  });

  testClient('single click on a folder selects it and toggles collapsed state', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(),
      ),
    );

    final folder = web.document.querySelector('.file-tree-item.folder')!;

    // The folder starts collapsed (aria-expanded="false") because it is not
    // 'lib' and not a parent of the active file.
    expect(folder.getAttribute('aria-expanded'), 'false');

    // A single click should expand the folder.
    (folder as web.HTMLElement).click();
    await pumpEventQueue();

    expect(folder.getAttribute('aria-expanded'), 'true');

    // A second click should collapse the folder again.
    folder.click();
    await pumpEventQueue();

    expect(folder.getAttribute('aria-expanded'), 'false');
  });

  testClient('a stationary touch long press opens the file context menu', (tester) async {
    final contextMenu = ContextMenuController();
    final file = _pumpFileTreeWithFile(tester, workspace, contextMenu);
    file.dispatchEvent(_touch('pointerdown'));
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(contextMenu.isOpen, isTrue);
    expect(contextMenu.items.whereType<ContextMenuItem>().map((item) => item.label), contains('Rename'));
    file.dispatchEvent(_touch('pointerup'));
  });

  testClient('long pressing a folder disclosure opens the folder context menu', (tester) async {
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(state: _stateWithFolder(workspace), actions: _actions(), contextMenu: contextMenu),
    );
    final folder = web.document.querySelector('.file-tree-item.folder') as web.HTMLElement;
    final disclosure = folder.querySelector('button') as web.HTMLElement;
    disclosure.dispatchEvent(_touch('pointerdown'));
    await Future<void>.delayed(const Duration(milliseconds: 750));
    expect(contextMenu.isOpen, isTrue);
    expect(contextMenu.items.whereType<ContextMenuItem>().map((item) => item.label), contains('New file'));
    disclosure.dispatchEvent(_touch('pointerup'));
    await pumpEventQueue();
    expect(contextMenu.isOpen, isTrue);
  });

  for (final interruption in ['pointermove', 'pointercancel', 'pointerup']) {
    testClient('touch $interruption before the hold ends does not open the menu', (tester) async {
      final contextMenu = ContextMenuController();
      final file = _pumpFileTreeWithFile(tester, workspace, contextMenu);
      file.dispatchEvent(_touch('pointerdown'));
      file.dispatchEvent(_touch(interruption, x: interruption == 'pointermove' ? 120 : 100));
      await Future<void>.delayed(const Duration(milliseconds: 750));
      expect(contextMenu.isOpen, isFalse);
      file.dispatchEvent(_touch('pointerup'));
    });
  }

  testClient('a native touch context menu opens once at its coordinates', (tester) async {
    final contextMenu = ContextMenuController();
    var openings = 0;
    contextMenu.addListener(() => openings++);
    final file = _pumpFileTreeWithFile(tester, workspace, contextMenu);
    file.dispatchEvent(_touch('pointerdown'));
    final nativeMenu = web.MouseEvent(
      'contextmenu',
      web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true),
    );
    file.dispatchEvent(nativeMenu);
    expect(nativeMenu.defaultPrevented, isTrue);
    expect(contextMenu.isOpen, isTrue);
    expect(contextMenu.x, 100);
    expect(contextMenu.y, 100);
    await Future<void>.delayed(const Duration(milliseconds: 750));
    expect(openings, 1);
    file.dispatchEvent(_touch('pointerup'));
  });

  testClient('a native context menu after the fallback does not open twice while touching', (tester) async {
    final contextMenu = ContextMenuController();
    var openings = 0;
    contextMenu.addListener(() => openings++);
    final file = _pumpFileTreeWithFile(tester, workspace, contextMenu);
    file.dispatchEvent(_touch('pointerdown'));
    await Future<void>.delayed(const Duration(milliseconds: 750));
    expect(openings, 1);
    file.dispatchEvent(web.MouseEvent('contextmenu', web.MouseEventInit(bubbles: true, cancelable: true)));
    expect(openings, 1);
    file.dispatchEvent(_touch('pointerup'));
  });

  for (final hasContextMenu in [true, false]) {
    testClient('coarse pointers disable dragging ${hasContextMenu ? 'with' : 'without'} a context menu', (tester) {
      _withPointerMode(
        coarse: true,
        run: () {
          final file = _pumpFileTreeWithFile(tester, workspace, hasContextMenu ? ContextMenuController() : null);
          expect(file.draggable, isFalse);
        },
      );
    });
  }

  testClient('dragging remains available for a fine pointer', (tester) {
    _withPointerMode(
      coarse: false,
      run: () {
        final file = _pumpFileTreeWithFile(tester, workspace, ContextMenuController());
        expect(file.draggable, isTrue);
        final transfer = web.DataTransfer();
        final drag = web.DragEvent(
          'dragstart',
          web.DragEventInit(dataTransfer: transfer, bubbles: true, cancelable: true),
        );
        file.dispatchEvent(drag);
        expect(drag.defaultPrevented, isFalse);
        expect(transfer.getData('text/plain'), 'example.txt');
      },
    );
  });

  testClient('touching a file leaves pointerdown uncancelled and the file clickable', (tester) async {
    var opened = 0;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(openWorkspaceFile: (_) async => opened++),
        contextMenu: ContextMenuController(),
      ),
    );
    final file = web.document.querySelector('.file-tree-item.file') as web.HTMLElement;
    final down = _touch('pointerdown');
    file.dispatchEvent(down);
    expect(down.defaultPrevented, isFalse);
    file.dispatchEvent(_touch('pointerup'));
    // The browser normally generates this click after a tap.
    file.click();
    await pumpEventQueue();
    expect(opened, 1);
  });

  testClient('uses the injected delete confirmation callback via context menu', (tester) async {
    String? confirmationMessage;
    String? deletedPath;
    final contextMenu = ContextMenuController();

    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace, dirty: true),
        actions: _actions(
          deleteFile: (path) async {
            deletedPath = path;
          },
        ),
        confirmDelete: (message) {
          confirmationMessage = message;
          return true;
        },
        contextMenu: contextMenu,
      ),
    );

    final file = web.document.querySelector('.file-tree-item.file') as web.HTMLElement;
    file.dispatchEvent(
      web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();

    expect(contextMenu.isOpen, isTrue);
    final deleteItem = contextMenu.items.whereType<ContextMenuItem>().firstWhere(
      (item) => item.label == 'Delete',
    );
    deleteItem.onPressed();
    await pumpEventQueue();

    expect(confirmationMessage, contains('unsaved editor changes'));
    expect(deletedPath, 'example.txt');
  });

  web.KeyboardEvent deleteKeyEvent(_Platform platform) {
    return switch (platform) {
      _Platform.macOS => web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(key: 'Backspace', metaKey: true, bubbles: true, cancelable: true),
      ),
      _Platform.windows => web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(key: 'Delete', bubbles: true, cancelable: true),
      ),
    };
  }

  for (final platform in _Platform.values) {
    testClient(
      'delete shortcut fires delete confirmation on ${platform.name}',
      skip: platform != _hostPlatform,
      (tester) async {
        var confirmCalls = 0;
        String? confirmationMessage;

        tester.pumpComponent(
          FileTreeView(
            state: _state(workspace),
            actions: _actions(),
            confirmDelete: (message) {
              confirmCalls++;
              confirmationMessage = message;
              return false;
            },
          ),
        );

        final file = web.document.querySelector('.file-tree-item.file') as web.HTMLElement;
        file.dispatchEvent(deleteKeyEvent(platform));
        await pumpEventQueue();

        expect(confirmCalls, 1);
        expect(confirmationMessage, contains('This cannot be undone.'));
      },
    );
  }

  for (final platform in _Platform.values) {
    testClient(
      'deletes the focused file on shortcut after confirmation on ${platform.name}',
      skip: platform != _hostPlatform,
      (tester) async {
        String? deletedPath;

        tester.pumpComponent(
          FileTreeView(
            state: _state(workspace),
            actions: _actions(
              deleteFile: (path) async {
                deletedPath = path;
              },
            ),
            confirmDelete: (_) => true,
          ),
        );

        final file = web.document.querySelector('.file-tree-item.file') as web.HTMLElement;
        file.dispatchEvent(deleteKeyEvent(platform));
        await pumpEventQueue();

        expect(deletedPath, 'example.txt');
      },
    );
  }

  final renameEntries = {
    'file': (rowSelector: '.file-tree-item.file', buildState: _state),
    'folder': (rowSelector: '.file-tree-item.folder', buildState: _stateWithFolder),
  };
  for (final entry in renameEntries.entries) {
    for (final platform in _Platform.values) {
      testClient(
        'delete shortcut does not delete ${entry.key} while renaming it on ${platform.name}',
        skip: platform != _hostPlatform,
        (tester) async {
          var confirmCalls = 0;
          String? deletedPath;
          final contextMenu = ContextMenuController();

          tester.pumpComponent(
            FileTreeView(
              state: entry.value.buildState(workspace),
              actions: _actions(
                deleteFile: (path) async {
                  deletedPath = path;
                },
                deleteFolder: (path) async {
                  deletedPath = path;
                },
              ),
              confirmDelete: (_) {
                confirmCalls++;
                return true;
              },
              contextMenu: contextMenu,
            ),
          );

          final row = web.document.querySelector(entry.value.rowSelector) as web.HTMLElement;
          row.dispatchEvent(
            web.MouseEvent(
              'contextmenu',
              web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true),
            ),
          );
          await pumpEventQueue();
          contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'Rename').onPressed();
          await pumpEventQueue();

          final input = web.document.querySelector('.file-tree-input') as web.HTMLElement?;
          expect(input, isNotNull);
          input!.dispatchEvent(deleteKeyEvent(platform));
          await pumpEventQueue();

          expect(confirmCalls, 0);
          expect(deletedPath, isNull);
        },
      );
    }
  }

  testClient('folder context menu provides "Use as root" option', (tester) async {
    String? focusedPath;
    final contextMenu = ContextMenuController();

    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(
          focusPath: (path) {
            focusedPath = path;
          },
        ),
        contextMenu: contextMenu,
      ),
    );

    final folder = web.document.querySelector('.file-tree-item.folder') as web.HTMLElement;
    folder.dispatchEvent(
      web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();

    expect(contextMenu.isOpen, isTrue);
    final useAsRootItem = contextMenu.items.whereType<ContextMenuItem>().firstWhere(
      (item) => item.label == 'Use as root',
    );
    useAsRootItem.onPressed();

    expect(focusedPath, 'src');
  });

  testClient('folder context menu adds a picked file to that folder', (tester) async {
    final parents = <String>[];
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(
          addFile: (parentPath, name, size, readBytes) async {
            parents.add(parentPath);
            return FileActionResult.added;
          },
        ),
        contextMenu: contextMenu,
      ),
    );
    final input = _stubFilePicker();

    (web.document.querySelector('.file-tree-item.folder') as web.HTMLElement).dispatchEvent(
      web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();
    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'Add from device…').onPressed();
    await _pickFileFrom(input, 'logo.png');

    expect(parents, ['src']);
  });

  testClient('nested folder context menu adds a picked file to the nested folder', (tester) async {
    final parents = <String>[];
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(
        state: FileTreeState(
          root: FileTreeFolderNode(
            WorkspaceFolder(workspace: workspace, path: ''),
            children: [
              FileTreeFolderNode(
                WorkspaceFolder(workspace: workspace, path: 'lib'),
                children: [
                  FileTreeFolderNode(
                    WorkspaceFolder(workspace: workspace, path: 'lib/assets'),
                    children: const [],
                  ),
                ],
              ),
            ],
          ),
          activeFile: '',
          operationError: null,
          busy: false,
          dirtyEntries: const {},
          focusedPath: '',
        ),
        actions: _actions(
          addFile: (parentPath, name, size, readBytes) async {
            parents.add(parentPath);
            return FileActionResult.added;
          },
        ),
        contextMenu: contextMenu,
      ),
    );
    final input = _stubFilePicker();

    (web.document.querySelectorAll('.file-tree-item.folder').item(1) as web.HTMLElement).dispatchEvent(
      web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();
    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'Add from device…').onPressed();
    await _pickFileFrom(input, 'logo.png');

    expect(parents, ['lib/assets']);
  });

  testClient('context menu add from device items are disabled when state is busy', (tester) async {
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace, busy: true),
        actions: _actions(),
        contextMenu: contextMenu,
      ),
    );

    for (final selector in ['.file-tree-item.folder', '.file-tree-list']) {
      (web.document.querySelector(selector) as web.HTMLElement).dispatchEvent(
        web.MouseEvent(
          'contextmenu',
          web.MouseEventInit(clientX: 50, clientY: 50, bubbles: true, cancelable: true),
        ),
      );
      await pumpEventQueue();
      final item = contextMenu.items.whereType<ContextMenuItem>().firstWhere(
        (item) => item.label == 'Add from device…',
      );
      expect(item.disabled, isTrue, reason: selector);
      contextMenu.hide();
      await pumpEventQueue();
    }
  });

  testClient('tree background context menu adds a picked file to the root while a folder is selected', (
    tester,
  ) async {
    final parents = <String>[];
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(
          addFile: (parentPath, name, size, readBytes) async {
            parents.add(parentPath);
            return FileActionResult.added;
          },
        ),
        contextMenu: contextMenu,
      ),
    );
    final input = _stubFilePicker();

    (web.document.querySelector('.file-tree-item.folder') as web.HTMLElement).click();
    await pumpEventQueue();
    (web.document.querySelector('.file-tree-list') as web.HTMLElement).dispatchEvent(
      web.MouseEvent(
        'contextmenu',
        web.MouseEventInit(clientX: 50, clientY: 50, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();
    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'Add from device…').onPressed();
    await _pickFileFrom(input, 'logo.png');

    expect(parents, ['']);
  });

  for (final focusedPath in ['', 'example', 'example/assets']) {
    testClient('tree background context menu offers creation actions at $focusedPath', (tester) async {
      final contextMenu = ContextMenuController();

      tester.pumpComponent(
        FileTreeView(
          state: _state(workspace, focusedPath: focusedPath, rootPath: focusedPath.isEmpty ? '' : 'example'),
          actions: _actions(),
          contextMenu: contextMenu,
        ),
      );

      final treeList = web.document.querySelector('.file-tree-list') as web.HTMLElement;
      treeList.dispatchEvent(
        web.MouseEvent(
          'contextmenu',
          web.MouseEventInit(clientX: 50, clientY: 50, bubbles: true, cancelable: true),
        ),
      );
      await pumpEventQueue();

      expect(contextMenu.isOpen, isTrue);
      expect(
        contextMenu.items.whereType<ContextMenuItem>().map((item) => item.label),
        ['New file', 'New folder', 'Add from device…'],
      );
    });
  }

  testClient('file creation input does not render confirm or cancel buttons', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    newFileButton.click();
    await pumpEventQueue();

    expect(web.document.querySelector('.file-tree-input'), isNotNull);
    expect(web.document.querySelector('.file-tree-action.confirm'), isNull);
    expect(web.document.querySelector('.file-tree-action.delete'), isNull);
  });

  testClient('pressing Enter when creation input is empty shows warning message and invalid style', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    newFileButton.click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);
    expect(web.document.querySelector('.file-tree-validation'), isNull);
    expect(input!.classList.contains('invalid'), isFalse);

    input.dispatchEvent(
      web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Enter', bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();

    final validation = web.document.querySelector('.file-tree-validation');
    expect(validation, isNotNull);
    expect(validation!.textContent, 'A name is required.');
    expect(input.classList.contains('invalid'), isTrue);
  });

  testClient('pressing Enter with valid name creates file and clears input', (tester) async {
    String? createdName;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(
          createFile: (parent, name) async {
            createdName = name;
          },
        ),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    newFileButton.click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);

    input!.value = 'new_component.dart';
    input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
    await pumpEventQueue();

    input.dispatchEvent(
      web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Enter', bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();

    expect(createdName, 'new_component.dart');
    expect(web.document.querySelector('.file-tree-input'), isNull);
  });

  testClient('pressing Escape cancels creation regardless of input content', (tester) async {
    String? createdName;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(
          createFile: (parent, name) async {
            createdName = name;
          },
        ),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    newFileButton.click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);

    input!.value = 'abandoned_file.dart';
    input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
    await pumpEventQueue();

    input.dispatchEvent(
      web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Escape', bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();

    expect(createdName, isNull);
    expect(web.document.querySelector('.file-tree-input'), isNull);
  });

  testClient('losing focus (blur) with valid name creates file', (tester) async {
    String? createdName;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(
          createFile: (parent, name) async {
            createdName = name;
          },
        ),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    newFileButton.click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);

    input!.value = 'confirmed_by_blur.dart';
    input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
    await pumpEventQueue();

    input.dispatchEvent(web.FocusEvent('blur', web.FocusEventInit(bubbles: true)));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await pumpEventQueue();

    expect(createdName, 'confirmed_by_blur.dart');
    expect(web.document.querySelector('.file-tree-input'), isNull);
  });

  testClient('losing focus (blur) with empty input cancels creation', (tester) async {
    String? createdName;
    tester.pumpComponent(
      FileTreeView(
        state: _state(workspace),
        actions: _actions(
          createFile: (parent, name) async {
            createdName = name;
          },
        ),
      ),
    );

    final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement?;
    addButton!.click();
    await pumpEventQueue();

    final newFileButton = web.document.querySelectorAll('.dropdown-menu-item').item(0) as web.HTMLButtonElement;
    newFileButton.click();
    await pumpEventQueue();

    final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement?;
    expect(input, isNotNull);

    input!.dispatchEvent(web.FocusEvent('blur', web.FocusEventInit(bubbles: true)));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await pumpEventQueue();

    expect(createdName, isNull);
    expect(web.document.querySelector('.file-tree-input'), isNull);
  });

  testClient('expands a collapsed folder when an entry is dropped into it', (tester) async {
    final moves = <(String, String)>[];
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(
          moveEntry: (sourcePath, targetPath) async => moves.add((sourcePath, targetPath)),
        ),
      ),
    );

    expect(web.document.querySelector('.file-tree-item.folder')!.getAttribute('aria-expanded'), 'false');

    final dataTransfer = web.DataTransfer()..setData('text/plain', 'example.txt');
    web.document
        .querySelector('.file-tree-folder')!
        .dispatchEvent(
          web.DragEvent(
            'drop',
            web.DragEventInit(dataTransfer: dataTransfer, bubbles: true, cancelable: true),
          ),
        );
    await pumpEventQueue();

    expect(moves, [('example.txt', 'src')]);
    expect(web.document.querySelector('.file-tree-item.folder')!.getAttribute('aria-expanded'), 'true');
  });

  testClient('expands a collapsed selected folder when a file is added to it without opening a tab', (tester) async {
    final tree = _pumpAddingTree(tester, workspace, _libState(workspace));

    // Clicking lib selects it and collapses the initially expanded folder.
    _libRow().click();
    await pumpEventQueue();
    expect(_libRow().getAttribute('aria-expanded'), 'false');

    await _pickFile('archive.zip', [1]);

    expect(tree.value.activeFile, isEmpty);
    expect(_libRow().getAttribute('aria-expanded'), 'true');
    final newRow = web.document.querySelector('.file-tree-item.file[title^="lib/archive.zip"]');
    expect(newRow, isNotNull);
    expect(newRow!.classList.contains('selected'), isTrue);
  });

  testClient('expands a collapsed folder when a file is added through its context menu', (tester) async {
    final contextMenu = ContextMenuController();
    _pumpAddingTree(tester, workspace, _stateWithFolder(workspace), contextMenu: contextMenu);
    final input = _stubFilePicker();
    expect(_folderRow('src').getAttribute('aria-expanded'), 'false');

    _folderRow('src').dispatchEvent(
      web.MouseEvent('contextmenu', web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();
    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'Add from device…').onPressed();
    await _pickFileFrom(input, 'archive.zip');

    expect(_folderRow('src').getAttribute('aria-expanded'), 'true');
    expect(web.document.querySelector('.file-tree-item.file[title^="src/archive.zip"]'), isNotNull);
  });

  testClient('expands every collapsed ancestor when a file is added to a nested folder', (tester) async {
    _pumpAddingTree(tester, workspace, _nestedState(workspace));

    // Expand assets, then select and collapse assets/images, then collapse
    // assets through its disclosure button so the selection stays on images.
    _folderRow('assets').click();
    await pumpEventQueue();
    _folderRow('assets/images').click();
    await pumpEventQueue();
    _folderRow('assets/images').click();
    await pumpEventQueue();
    (_folderRow('assets').querySelector('.file-tree-disclosure') as web.HTMLElement).click();
    await pumpEventQueue();
    expect(_folderRow('assets').getAttribute('aria-expanded'), 'false');
    expect(web.document.querySelector('.file-tree-item.folder[title="assets/images"]'), isNull);

    await _pickFile('archive.zip', [1]);

    expect(_folderRow('assets').getAttribute('aria-expanded'), 'true');
    expect(_folderRow('assets/images').getAttribute('aria-expanded'), 'true');
    expect(web.document.querySelector('.file-tree-item.file[title^="assets/images/archive.zip"]'), isNotNull);
  });

  testClient('expands a folder again when another file is added after the user collapsed it', (tester) async {
    _pumpAddingTree(tester, workspace, _libState(workspace));

    _libRow().click();
    await pumpEventQueue();
    await _pickFile('first.zip', [1]);
    expect(_libRow().getAttribute('aria-expanded'), 'true');

    _libRow().click();
    await pumpEventQueue();
    expect(_libRow().getAttribute('aria-expanded'), 'false');

    await _pickFile('second.zip', [1]);
    expect(_libRow().getAttribute('aria-expanded'), 'true');
  });

  testClient('does not expand a collapsed folder when adding a file fails', (tester) async {
    final contextMenu = ContextMenuController();
    tester.pumpComponent(
      FileTreeView(
        state: _stateWithFolder(workspace),
        actions: _actions(addFile: (_, _, _, _) async => FileActionResult.failed),
        contextMenu: contextMenu,
      ),
    );
    final input = _stubFilePicker();

    _folderRow('src').dispatchEvent(
      web.MouseEvent('contextmenu', web.MouseEventInit(clientX: 100, clientY: 100, bubbles: true, cancelable: true)),
    );
    await pumpEventQueue();
    contextMenu.items.whereType<ContextMenuItem>().firstWhere((item) => item.label == 'Add from device…').onPressed();
    await _pickFileFrom(input, 'big.bin');

    expect(_folderRow('src').getAttribute('aria-expanded'), 'false');
  });

  testClient('expands lib and the ancestors of the active file on mount', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _nestedState(workspace, activeFile: 'assets/images/logo.png'),
        actions: _actions(),
      ),
    );

    expect(_libRow().getAttribute('aria-expanded'), 'true');
    expect(_folderRow('assets').getAttribute('aria-expanded'), 'true');
    expect(_folderRow('assets/images').getAttribute('aria-expanded'), 'true');
    expect(_folderRow('docs').getAttribute('aria-expanded'), 'false');
  });

  testClient('expands a remounted folder that contains the active file', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _nestedState(workspace, activeFile: 'assets/images/logo.png'),
        actions: _actions(),
      ),
    );

    final disclosure = _folderRow('assets').querySelector('.file-tree-disclosure') as web.HTMLElement;
    disclosure.click();
    await pumpEventQueue();
    expect(web.document.querySelector('.file-tree-item.folder[title="assets/images"]'), isNull);
    disclosure.click();
    await pumpEventQueue();

    expect(_folderRow('assets/images').getAttribute('aria-expanded'), 'true');
  });

  testClient('keeps the active file visible after a cancelled create elsewhere and a collapse and expand', (
    tester,
  ) async {
    tester.pumpComponent(
      FileTreeView(
        state: _nestedState(workspace, activeFile: 'assets/images/logo.png'),
        actions: _actions(),
      ),
    );

    // Select docs, start a new folder in it and cancel. The reveal request now
    // points at docs instead of the active file.
    _folderRow('docs').click();
    await pumpEventQueue();
    web.document
        .querySelector('.file-tree-header .file-tree-add-button')!
        .dispatchEvent(web.MouseEvent('click', web.MouseEventInit(bubbles: true)));
    await pumpEventQueue();
    (web.document.querySelectorAll('.dropdown-menu-item').item(1) as web.HTMLButtonElement).click();
    await pumpEventQueue();
    web.document
        .querySelector('.file-tree-input')!
        .dispatchEvent(
          web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Escape', bubbles: true, cancelable: true)),
        );
    await pumpEventQueue();

    final disclosure = _folderRow('assets').querySelector('.file-tree-disclosure') as web.HTMLElement;
    disclosure.click();
    await pumpEventQueue();
    disclosure.click();
    await pumpEventQueue();

    expect(_folderRow('assets/images').getAttribute('aria-expanded'), 'true');
  });

  testClient('keeps the active file visible after adding a file elsewhere and a collapse and expand', (tester) async {
    tester.pumpComponent(
      FileTreeView(
        state: _nestedState(workspace, activeFile: 'assets/images/logo.png'),
        actions: _actions(),
      ),
    );

    // The added file opens no tab, so the active file stays in assets/images
    // while the reveal request moves to the new file in docs.
    _folderRow('docs').click();
    await pumpEventQueue();
    await _pickFile('archive.zip', [1]);

    final disclosure = _folderRow('assets').querySelector('.file-tree-disclosure') as web.HTMLElement;
    disclosure.click();
    await pumpEventQueue();
    disclosure.click();
    await pumpEventQueue();

    expect(_folderRow('assets/images').getAttribute('aria-expanded'), 'true');
  });

  testClient('expands the collapsed ancestors of a newly active file', (tester) async {
    final tree = ValueNotifier(_nestedState(workspace));
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      tree.dispose();
    });
    tester.pumpComponent(
      ListenableBuilder(
        listenable: tree,
        builder: (_) => FileTreeView(state: tree.value, actions: _actions()),
      ),
    );
    expect(_folderRow('assets').getAttribute('aria-expanded'), 'false');

    tree.value = _nestedState(workspace, activeFile: 'assets/images/logo.png');
    await pumpEventQueue();

    expect(_folderRow('assets').getAttribute('aria-expanded'), 'true');
    expect(_folderRow('assets/images').getAttribute('aria-expanded'), 'true');
    expect(_folderRow('docs').getAttribute('aria-expanded'), 'false');
  });

  testClient('does not render ignored files and folders', (tester) {
    tester.pumpComponent(
      FileTreeView(
        state: FileTreeState(
          root: FileTreeFolderNode(
            WorkspaceFolder(workspace: workspace, path: ''),
            children: [
              FileTreeFolderNode(
                WorkspaceFolder(workspace: workspace, path: '.dart_tool'),
                isIgnored: true,
                children: [
                  FileTreeFileNode(
                    WorkspaceFile(workspace: workspace, path: '.dart_tool/package_config.json'),
                    openable: true,
                    isIgnored: true,
                  ),
                ],
              ),
              FileTreeFolderNode(
                WorkspaceFolder(workspace: workspace, path: 'lib'),
                children: [
                  FileTreeFileNode(
                    WorkspaceFile(workspace: workspace, path: 'lib/main.dart'),
                    openable: true,
                  ),
                ],
              ),
              FileTreeFileNode(
                WorkspaceFile(workspace: workspace, path: '.env'),
                openable: true,
                isIgnored: true,
              ),
              FileTreeFileNode(
                WorkspaceFile(workspace: workspace, path: 'pubspec.yaml'),
                openable: true,
              ),
            ],
          ),
          activeFile: '',
          operationError: null,
          busy: false,
          dirtyEntries: const {},
          focusedPath: '',
        ),
        actions: _actions(),
      ),
    );

    expect(web.document.querySelector('.file-tree-item.folder[title=".dart_tool"]'), isNull);
    expect(web.document.querySelector('.file-tree-item.file[title=".env"]'), isNull);
    expect(web.document.querySelector('.file-tree-item.folder[title="lib"]'), isNotNull);
    expect(web.document.querySelector('.file-tree-item.file[title="pubspec.yaml"]'), isNotNull);
  });

  testClient('uses monospace font and aligns sibling arrows and child icons across depths', (tester) async {
    tester.pumpComponent(
      div(styles: const Styles(width: Unit.pixels(240)), [
        Style(styles: [...appStyles, ...IconButton.styles, ...FileTreeView.styles]),
        FileTreeView(
          state: FileTreeState(
            root: FileTreeFolderNode(
              WorkspaceFolder(workspace: workspace, path: ''),
              children: [
                FileTreeFolderNode(
                  WorkspaceFolder(workspace: workspace, path: 'lib'),
                  children: [
                    FileTreeFolderNode(
                      WorkspaceFolder(workspace: workspace, path: 'lib/src'),
                      children: [
                        FileTreeFileNode(
                          WorkspaceFile(workspace: workspace, path: 'lib/src/helper.dart'),
                          openable: true,
                        ),
                      ],
                    ),
                    FileTreeFileNode(
                      WorkspaceFile(workspace: workspace, path: 'lib/main.dart'),
                      openable: true,
                    ),
                  ],
                ),
                FileTreeFileNode(
                  WorkspaceFile(workspace: workspace, path: 'pubspec.yaml'),
                  openable: true,
                ),
              ],
            ),
            activeFile: 'lib/main.dart',
            operationError: null,
            busy: false,
            dirtyEntries: const {},
            focusedPath: '',
          ),
          actions: _actions(),
        ),
      ]),
    );

    // Expand nested `lib/src` folder (root `lib` expands automatically for `activeFile`? No, expand both if needed).
    for (final path in ['lib', 'lib/src']) {
      final folderRow = web.document.querySelector('.file-tree-item.folder[title="$path"]') as web.HTMLElement;
      if (folderRow.getAttribute('aria-expanded') != 'true') {
        (folderRow.querySelector('.file-tree-disclosure') as web.HTMLButtonElement).click();
        await pumpEventQueue();
      }
    }

    final libFolderRow = web.document.querySelector('.file-tree-item.folder[title="lib"]') as web.HTMLElement;
    final srcFolderRow = web.document.querySelector('.file-tree-item.folder[title="lib/src"]') as web.HTMLElement;
    final helperFileRow =
        web.document.querySelector('.file-tree-item.file[title="lib/src/helper.dart"]') as web.HTMLElement;
    final mainFileRow = web.document.querySelector('.file-tree-item.file[title="lib/main.dart"]') as web.HTMLElement;
    final pubspecFileRow = web.document.querySelector('.file-tree-item.file[title="pubspec.yaml"]') as web.HTMLElement;

    // (a) Monospace font family matching editor tabs on rows and inputs.
    expect(web.window.getComputedStyle(libFolderRow).fontFamily, contains('monospace'));
    expect(web.window.getComputedStyle(pubspecFileRow).fontFamily, contains('monospace'));
    final preparedInput = web.document.querySelector('.file-tree-input-prepared') as web.HTMLInputElement;
    expect(web.window.getComputedStyle(preparedInput).fontFamily, contains('monospace'));

    double centerX(web.Element el) {
      final rect = el.getBoundingClientRect();
      return rect.left + rect.width / 2;
    }

    // (b) Folder disclosure arrow and sibling file icons at the same depth align horizontally.
    expect(pubspecFileRow.querySelector('.file-tree-disclosure.spacer'), isNull);
    final libArrow = libFolderRow.querySelector('.file-tree-disclosure')!;
    final pubspecIcon = pubspecFileRow.querySelector('.file-tree-icon')!;
    expect(centerX(pubspecIcon), closeTo(centerX(libArrow), 0.5));

    final srcArrow = srcFolderRow.querySelector('.file-tree-disclosure')!;
    final mainIcon = mainFileRow.querySelector('.file-tree-icon')!;
    expect(centerX(mainIcon), closeTo(centerX(srcArrow), 0.5));

    // (c) Icons (and subfolder arrows) inside a folder align with the parent folder's icon.
    final libFolderIconRect = libFolderRow.querySelector('.file-tree-icon')!.getBoundingClientRect();
    final mainIconRect = mainIcon.getBoundingClientRect();
    expect(mainIconRect.left, closeTo(libFolderIconRect.left, 0.5));
    expect(mainIconRect.right, closeTo(libFolderIconRect.right, 0.5));
    expect(centerX(srcArrow), closeTo(libFolderIconRect.left + libFolderIconRect.width / 2, 0.5));

    final srcFolderIconRect = srcFolderRow.querySelector('.file-tree-icon')!.getBoundingClientRect();
    final helperIconRect = helperFileRow.querySelector('.file-tree-icon')!.getBoundingClientRect();
    expect(helperIconRect.left, closeTo(srcFolderIconRect.left, 0.5));
    expect(helperIconRect.right, closeTo(srcFolderIconRect.right, 0.5));

    // Selection indicator: 6px rounded light-grey box with no hairline outline.
    expect(mainFileRow.classList.contains('active'), isTrue);
    final activeBg = web.window.getComputedStyle(mainFileRow).backgroundColor;
    final unselectedBg = web.window.getComputedStyle(pubspecFileRow).backgroundColor;
    expect(activeBg, isNot(unselectedBg));

    pubspecFileRow.click();
    await pumpEventQueue();
    expect(pubspecFileRow.classList.contains('selected'), isTrue);
    final selectedStyle = web.window.getComputedStyle(pubspecFileRow);
    expect(selectedStyle.outlineStyle, 'none');
    expect(selectedStyle.borderTopLeftRadius, '6px');
    expect(selectedStyle.borderTopRightRadius, '6px');
    expect(selectedStyle.borderBottomLeftRadius, '6px');
    expect(selectedStyle.borderBottomRightRadius, '6px');
    expect(selectedStyle.backgroundColor, activeBg);

    // Keyboard focus indicator (:focus-visible) renders a 1px inset outline in
    // the darkest DartPad logo blue (#01579B).
    pubspecFileRow.focus();
    await pumpEventQueue();
    expect(pubspecFileRow.matches(':focus-visible'), isTrue);
    final focusedFileStyle = web.window.getComputedStyle(pubspecFileRow);
    expect(focusedFileStyle.outlineStyle, 'solid');
    expect(focusedFileStyle.outlineWidth, '1px');
    expect(focusedFileStyle.outlineOffset, '-1px');
    expect(focusedFileStyle.outlineColor, 'rgb(1, 87, 155)');

    libFolderRow.focus();
    await pumpEventQueue();
    expect(libFolderRow.matches(':focus-visible'), isTrue);
    final focusedFolderStyle = web.window.getComputedStyle(libFolderRow);
    expect(focusedFolderStyle.outlineStyle, 'solid');
    expect(focusedFolderStyle.outlineWidth, '1px');
    expect(focusedFolderStyle.outlineOffset, '-1px');
    expect(focusedFolderStyle.outlineColor, 'rgb(1, 87, 155)');
    libFolderRow.blur();

    // No vertical indent-guide hairline pseudo-element inside expanded folders.
    final folderContainer = libFolderRow.closest('.file-tree-folder')!;
    expect(web.window.getComputedStyle(folderContainer, '::after').content, 'none');
  });

  testClient('renders real Dart SVG logo for .dart files', (tester) {
    tester.pumpComponent(
      FileTreeView(
        state: FileTreeState(
          root: FileTreeFolderNode(
            WorkspaceFolder(workspace: workspace, path: ''),
            children: [
              FileTreeFileNode(
                WorkspaceFile(workspace: workspace, path: 'main.dart'),
                openable: true,
              ),
              FileTreeFileNode(
                WorkspaceFile(workspace: workspace, path: 'pubspec.yaml'),
                openable: true,
              ),
            ],
          ),
          activeFile: 'main.dart',
          operationError: null,
          busy: false,
          dirtyEntries: const {},
          focusedPath: '',
        ),
        actions: _actions(),
      ),
    );

    final dartIcon =
        web.document.querySelector('.file-tree-item.file[title="main.dart"] .file-tree-icon.file-icon-dart')
            as web.HTMLImageElement?;
    expect(dartIcon, isNotNull);
    expect(dartIcon!.getAttribute('src'), 'images/dart-192.svg');
    expect(dartIcon.getAttribute('draggable'), 'false');

    final yamlIcon = web.document.querySelector(
      '.file-tree-item.file[title="pubspec.yaml"] .file-tree-icon.file-icon-yaml',
    );
    expect(yamlIcon, isNotNull);
    expect(yamlIcon!.tagName.toLowerCase(), 'svg');
  });
}

/// Opens the header "New file or folder" menu, picks [itemIndex], and confirms
/// the creation input with [name].
Future<void> _createViaHeaderMenu({
  required int itemIndex,
  required String name,
}) async {
  final addButton = web.document.querySelector('.file-tree-header .file-tree-add-button') as web.HTMLButtonElement;
  addButton.click();
  await pumpEventQueue();

  (web.document.querySelectorAll('.dropdown-menu-item').item(itemIndex) as web.HTMLButtonElement).click();
  await pumpEventQueue();

  await _confirmCreationInput(name);
}

/// Chooses "Add from Device…" in the header menu and picks a file named
/// [name] containing [bytes], returning the hidden file input.
Future<web.HTMLInputElement> _pickFile(String name, List<int> bytes) async {
  final input = web.document.querySelector('.file-tree-file-input') as web.HTMLInputElement;
  input.addEventListener('click', ((web.Event event) => event.preventDefault()).toJS);
  (web.document.querySelector('.file-tree-add-button') as web.HTMLButtonElement).click();
  await pumpEventQueue();
  (web.document.querySelectorAll('.dropdown-menu-item').item(2) as web.HTMLButtonElement).click();
  await pumpEventQueue();

  final transfer = web.DataTransfer();
  transfer.items.add(web.File([Uint8List.fromList(bytes).toJS].toJS, name));
  input.files = transfer.files;
  input.dispatchEvent(web.Event('change'));
  await pumpEventQueue();
  return input;
}

/// Types [name] into the open creation input and confirms it with Enter.
Future<void> _confirmCreationInput(String name) async {
  final input = web.document.querySelector('.file-tree-input') as web.HTMLInputElement;
  input.value = name;
  input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
  await pumpEventQueue();

  input.dispatchEvent(
    web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Enter', bubbles: true, cancelable: true)),
  );
  await pumpEventQueue();
}

FileTreeState _state(
  WorkspaceResourceApi workspace, {
  bool openable = true,
  bool dirty = false,
  String focusedPath = '',
  String rootPath = '',
  bool busy = false,
}) {
  const path = 'example.txt';
  return FileTreeState(
    root: FileTreeFolderNode(
      WorkspaceFolder(workspace: workspace, path: ''),
      children: [
        FileTreeFileNode(
          WorkspaceFile(workspace: workspace, path: path),
          openable: openable,
        ),
      ],
    ),
    activeFile: '',
    operationError: null,
    busy: busy,
    dirtyEntries: dirty ? const {path} : const {},
    focusedPath: focusedPath,
    rootPath: rootPath,
  );
}

FileTreeState _stateWithFolder(WorkspaceResourceApi workspace, {bool busy = false}) {
  return FileTreeState(
    root: FileTreeFolderNode(
      WorkspaceFolder(workspace: workspace, path: ''),
      children: [
        FileTreeFolderNode(
          WorkspaceFolder(workspace: workspace, path: 'src'),
          children: [
            FileTreeFileNode(
              WorkspaceFile(workspace: workspace, path: 'src/utils.dart'),
              openable: true,
            ),
          ],
        ),
      ],
    ),
    activeFile: '',
    operationError: null,
    busy: busy,
    dirtyEntries: const {},
    focusedPath: '',
  );
}

/// A tree with a `lib` folder holding `lib/main.dart` plus [extraLibFiles].
FileTreeState _libState(
  WorkspaceResourceApi workspace, {
  List<String> extraLibFiles = const [],
  String activeFile = '',
}) {
  return FileTreeState(
    root: FileTreeFolderNode(
      WorkspaceFolder(workspace: workspace, path: ''),
      children: [
        FileTreeFolderNode(
          WorkspaceFolder(workspace: workspace, path: 'lib'),
          children: [
            for (final path in {'lib/main.dart', ...extraLibFiles})
              FileTreeFileNode(WorkspaceFile(workspace: workspace, path: path), openable: true),
          ],
        ),
      ],
    ),
    activeFile: activeFile,
    operationError: null,
    busy: false,
    dirtyEntries: const {},
    focusedPath: '',
  );
}

web.HTMLElement _libRow() => _folderRow('lib');

web.HTMLElement _folderRow(String path) =>
    web.document.querySelector('.file-tree-item.folder[title="$path"]') as web.HTMLElement;

/// A tree with `lib/main.dart`, `assets/images/logo.png` and `docs/readme.md`.
FileTreeState _nestedState(WorkspaceResourceApi workspace, {String activeFile = ''}) {
  FileTreeFileNode file(String path) =>
      FileTreeFileNode(WorkspaceFile(workspace: workspace, path: path), openable: true);
  return FileTreeState(
    root: FileTreeFolderNode(
      WorkspaceFolder(workspace: workspace, path: ''),
      children: [
        FileTreeFolderNode(
          WorkspaceFolder(workspace: workspace, path: 'lib'),
          children: [file('lib/main.dart')],
        ),
        FileTreeFolderNode(
          WorkspaceFolder(workspace: workspace, path: 'assets'),
          children: [
            FileTreeFolderNode(
              WorkspaceFolder(workspace: workspace, path: 'assets/images'),
              children: [file('assets/images/logo.png')],
            ),
          ],
        ),
        FileTreeFolderNode(
          WorkspaceFolder(workspace: workspace, path: 'docs'),
          children: [file('docs/readme.md')],
        ),
      ],
    ),
    activeFile: activeFile,
    operationError: null,
    busy: false,
    dirtyEntries: const {},
    focusedPath: '',
  );
}

/// Pumps a [FileTreeView] whose `addFile` inserts the picked file into the
/// tree and returns [FileActionResult.added], so no tab opens and the active
/// file stays unchanged.
ValueNotifier<FileTreeState> _pumpAddingTree(
  ClientTester tester,
  WorkspaceResourceApi workspace,
  FileTreeState initial, {
  ContextMenuController? contextMenu,
}) {
  final tree = ValueNotifier(initial);
  addTearDown(() async {
    tester.binding.detachRootComponent();
    await pumpEventQueue();
    tree.dispose();
  });

  FileTreeFolderNode insert(FileTreeFolderNode folder, String parentPath, String path) {
    return FileTreeFolderNode(
      folder.resource as WorkspaceFolder,
      children: [
        for (final child in folder.children) child is FileTreeFolderNode ? insert(child, parentPath, path) : child,
        if (folder.resource.path == parentPath)
          FileTreeFileNode(WorkspaceFile(workspace: workspace, path: path), openable: false),
      ],
    );
  }

  tester.pumpComponent(
    ListenableBuilder(
      listenable: tree,
      builder: (_) => FileTreeView(
        state: tree.value,
        contextMenu: contextMenu,
        actions: _actions(
          addFile: (parentPath, name, _, _) async {
            final state = tree.value;
            tree.value = FileTreeState(
              root: insert(state.root, parentPath, joinWorkspacePath(parentPath, name)),
              activeFile: state.activeFile,
              operationError: state.operationError,
              busy: state.busy,
              dirtyEntries: state.dirtyEntries,
              focusedPath: state.focusedPath,
            );
            return FileActionResult.added;
          },
        ),
      ),
    ),
  );
  return tree;
}

FileTreeActions _actions({
  Future<void> Function(String parentPath, String name)? createFile,
  FileActionResult createFileResult = FileActionResult.opened,
  Future<FileActionResult> Function(String parentPath, String name, int size, Future<Uint8List> Function() readBytes)?
  addFile,
  Future<void> Function(String parentPath, String name)? createFolder,
  Future<void> Function(String path)? deleteFile,
  Future<void> Function(String path)? deleteFolder,
  FutureOr<void> Function(String path)? openWorkspaceFile,
  void Function(String path)? focusPath,
  Future<void> Function(String sourcePath, String targetFolderPath)? moveEntry,
}) {
  return FileTreeActions(
    createFile: (parent, name) async {
      await createFile?.call(parent, name);
      return createFileResult;
    },
    addFile: addFile ?? (_, _, _, _) async => FileActionResult.opened,
    createFolder: createFolder ?? (_, _) async {},
    renameFile: (_, _) async {},
    renameFolder: (_, _) async {},
    deleteFile: deleteFile ?? _noOpPathAsync,
    deleteFolder: deleteFolder ?? _noOpPathAsync,
    moveEntry: moveEntry ?? (_, _) async {},
    openWorkspaceFile: openWorkspaceFile ?? _noOpPathAsync,
    clearOperationError: () {},
    focusPath: focusPath ?? (_) {},
  );
}

web.HTMLElement _pumpFileTreeWithFile(
  ClientTester tester,
  WorkspaceResourceApi workspace,
  ContextMenuController? contextMenu,
) {
  tester.pumpComponent(
    FileTreeView(state: _state(workspace), actions: _actions(), contextMenu: contextMenu),
  );
  return web.document.querySelector('.file-tree-item.file') as web.HTMLElement;
}

void _withPointerMode({required bool coarse, required void Function() run}) {
  final originalMatchMedia = web.window.getProperty<JSFunction>('matchMedia'.toJS);
  web.window.setProperty(
    'matchMedia'.toJS,
    ((JSString query) => {'matches': coarse && query.toDart == '(pointer: coarse)'}.jsify()).toJS,
  );
  try {
    run();
  } finally {
    web.window.setProperty('matchMedia'.toJS, originalMatchMedia);
  }
}

web.PointerEvent _touch(String type, {int x = 100}) => web.PointerEvent(
  type,
  web.PointerEventInit(
    pointerType: 'touch',
    pointerId: 1,
    isPrimary: true,
    clientX: x,
    clientY: 100,
    bubbles: true,
    cancelable: true,
  ),
);

enum _Platform { macOS, windows }

final _hostPlatform = isMac ? _Platform.macOS : _Platform.windows;

Future<void> _noOpPathAsync(String _) async {}

/// Stops the hidden file input from opening the browser file picker.
web.HTMLInputElement _stubFilePicker() {
  final input = web.document.querySelector('.file-tree-file-input') as web.HTMLInputElement;
  input.addEventListener('click', ((web.Event event) => event.preventDefault()).toJS);
  return input;
}

/// Simulates picking a file named [name] in the hidden file [input].
Future<void> _pickFileFrom(web.HTMLInputElement input, String name) async {
  final transfer = web.DataTransfer();
  transfer.items.add(
    web.File(
      [
        Uint8List.fromList([1, 2, 3]).toJS,
      ].toJS,
      name,
    ),
  );
  input.files = transfer.files;
  input.dispatchEvent(web.Event('change'));
  await pumpEventQueue();
}
