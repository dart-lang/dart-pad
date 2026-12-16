// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'package:dartpad_frontend/features/shared/components/shortcut_definitions.dart';
import 'package:dartpad_frontend/features/shared/components/shortcuts_dialog.dart';
import 'package:jaspr/dom.dart' show Style, div;
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

final primaryShortcutCount = shortcutDefinitions.where((s) => s.isPrimary).length;
final allShortcutCount = shortcutDefinitions.length;

void main() {
  testClient('triggers onClose on Escape keydown', (tester) async {
    var closed = false;
    tester.pumpComponent(ShortcutsDialog(onClose: () => closed = true));
    await pumpEventQueue();

    final closeButton = web.document.querySelector(
      '.shortcuts-dialog-backdrop [aria-label="Close shortcuts dialog"]',
    );
    closeButton!.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(key: 'Escape', bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();
    expect(closed, isTrue);
  });

  testClient('renders shortcuts dialog and triggers onClose on close button click', (tester) async {
    var closed = false;
    tester.pumpComponent(ShortcutsDialog(onClose: () => closed = true));

    final dialog = web.document.querySelector('.shortcuts-dialog');
    expect(dialog, isNotNull);

    // Primary shortcut rows should match shortcut definitions.
    var rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, primaryShortcutCount);

    final closeBtn = dialog?.querySelector('[aria-label="Close shortcuts dialog"]') as web.HTMLButtonElement?;
    expect(closeBtn, isNotNull);
    closeBtn?.click();
    expect(closed, isTrue);
  });

  testClient('toggles between primary and extended shortcut list', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final toggleBtn = web.document.querySelector('.shortcuts-dialog-toggle-btn') as web.HTMLButtonElement?;
    expect(toggleBtn, isNotNull);
    expect(toggleBtn?.textContent, contains('Show more shortcuts'));

    // Expand
    toggleBtn?.click();
    await pumpEventQueue();

    var rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, allShortcutCount);
    expect(toggleBtn?.textContent, contains('Show fewer shortcuts'));

    // Collapse
    toggleBtn?.click();
    await pumpEventQueue();

    rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, primaryShortcutCount);
  });

  testClient('triggers onClose on backdrop click', (tester) async {
    var closed = false;
    tester.pumpComponent(ShortcutsDialog(onClose: () => closed = true));

    final backdrop = web.document.querySelector('.shortcuts-dialog-backdrop') as web.HTMLElement?;
    expect(backdrop, isNotNull);
    backdrop?.click();
    expect(closed, isTrue);
  });

  testClient('renders View category with Open command palette shortcut', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final categories = web.document.querySelectorAll('.shortcuts-dialog-category');
    final categoryTexts = [
      for (var i = 0; i < categories.length; i++) categories.item(i)?.textContent,
    ];
    expect(categoryTexts, contains('View'));

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    final rowLabels = [
      for (var i = 0; i < rows.length; i++)
        (rows.item(i) as web.HTMLElement).querySelector('.shortcuts-dialog-command')?.textContent,
    ];
    expect(rowLabels, contains('Open command palette'));
  });

  testClient('renders multiple key badges with "or" separator for alternative shortcuts', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    // Expand to see all shortcuts including findNext and foldCode.
    final toggleBtn = web.document.querySelector('.shortcuts-dialog-toggle-btn') as web.HTMLButtonElement?;
    expect(toggleBtn, isNotNull);
    toggleBtn?.click();
    await pumpEventQueue();

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    web.HTMLElement? findRow(String command) {
      for (var i = 0; i < rows.length; i++) {
        final row = rows.item(i) as web.HTMLElement;
        if (row.querySelector('.shortcuts-dialog-command')?.textContent == command) {
          return row;
        }
      }
      return null;
    }

    // Command with multiple key combos (Find next)
    final findNextRow = findRow('Find next');
    expect(findNextRow, isNotNull);
    final findNextKeys = findNextRow!.querySelectorAll('.shortcuts-dialog-key');
    expect(findNextKeys.length, 2);
    expect(findNextKeys.item(0)?.textContent, 'F3');
    expect(findNextKeys.item(1)?.textContent, resolveDisplayKey('Mod + G'));
    final findNextSeparator = findNextRow.querySelectorAll('.shortcuts-dialog-separator');
    expect(findNextSeparator.length, 1);
    expect(findNextSeparator.item(0)?.textContent, 'or');
    final findNextAlternatives = findNextRow.querySelectorAll('.shortcuts-dialog-alternative');
    expect(findNextAlternatives.length, 1);

    // Platform-dependent command (Fold code: 1 combo on macOS, 2 combos on other platforms)
    final foldCodeRow = findRow('Fold code');
    expect(foldCodeRow, isNotNull);
    final foldCodeKeys = foldCodeRow!.querySelectorAll('.shortcuts-dialog-key');
    final expectedFoldKeys = ShortcutDefinition.foldCode.resolvedDisplayKeys;
    expect(foldCodeKeys.length, expectedFoldKeys.length);
    for (var i = 0; i < expectedFoldKeys.length; i++) {
      expect(foldCodeKeys.item(i)?.textContent, expectedFoldKeys[i]);
    }
    final foldCodeSeparator = foldCodeRow.querySelectorAll('.shortcuts-dialog-separator');
    expect(foldCodeSeparator.length, expectedFoldKeys.length - 1);

    // Command palette shortcuts are displayed as alternatives.
    final commandPaletteRow = findRow('Open command palette');
    expect(commandPaletteRow, isNotNull);
    final commandPaletteKeys = commandPaletteRow!.querySelectorAll('.shortcuts-dialog-key');
    expect(commandPaletteKeys.length, 2);
    expect(commandPaletteKeys.item(0)?.textContent, resolveDisplayKey('Mod + K'));
    expect(commandPaletteKeys.item(1)?.textContent, resolveDisplayKey('Mod + Shift + P'));
    final commandPaletteSeparator = commandPaletteRow.querySelectorAll('.shortcuts-dialog-separator');
    expect(commandPaletteSeparator.length, 1);
  });

  testClient('renders search input without focusing it on open', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));
    await pumpEventQueue();

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    expect(input, isNotNull);
    expect(input?.placeholder, 'Search shortcuts...');
    final closeButton = web.document.querySelector('[aria-label="Close shortcuts dialog"]');
    expect(web.document.activeElement, equals(closeButton));
    expect(web.document.activeElement, isNot(equals(input)));
  });

  testClient('filters shortcuts by query and shows matching rows', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    expect(input, isNotNull);

    input!.value = 'Rename symbol';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, 1);
    final commandLabel = (rows.item(0) as web.HTMLElement).querySelector('.shortcuts-dialog-command')?.textContent;
    expect(commandLabel, 'Rename symbol');

    final toggleBtn = web.document.querySelector('.shortcuts-dialog-toggle-btn');
    expect(toggleBtn, isNull);
  });

  testClient('filters shortcuts by key combination including extended shortcuts', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    input!.value = 'F3';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, 2);
    final labels = [
      for (var i = 0; i < rows.length; i++)
        (rows.item(i) as web.HTMLElement).querySelector('.shortcuts-dialog-command')?.textContent,
    ];
    expect(labels, containsAll(['Find next', 'Find previous']));
  });

  testClient('shows empty message when no shortcuts match query', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    input!.value = 'nonexistent_query';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, 0);

    final empty = web.document.querySelector('.shortcuts-dialog-empty');
    expect(empty, isNotNull);
    expect(empty?.textContent, 'No matching shortcuts found');
  });

  testClient('keeps search input width when typing and clearing', (tester) async {
    tester.pumpComponent(
      div([
        Style(styles: ShortcutsDialog.styles),
        ShortcutsDialog(onClose: () {}),
      ]),
    );
    await pumpEventQueue();

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    final width = input!.getBoundingClientRect().width;
    expect(width, greaterThan(0));
    input.value = 'Rename symbol';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();

    expect(web.document.querySelector('[aria-label="Clear search"]'), isNull);
    expect(input.getBoundingClientRect().width, width);
    input.value = '';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, primaryShortcutCount);
    expect(input.value, '');
    expect(input.getBoundingClientRect().width, width);
  });

  testClient('Cmd+F or Ctrl+F focuses and selects search input', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));
    await pumpEventQueue();

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    input!.value = 'test';

    input.blur();
    expect(web.document.activeElement, isNot(equals(input)));

    web.document.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(key: 'f', metaKey: true, bubbles: true, cancelable: true),
      ),
    );
    await pumpEventQueue();

    expect(web.document.activeElement, equals(input));
  });

  testClient('matches normalized key combinations without unrelated shortcuts', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    expect(input, isNotNull);

    Future<List<String?>> searchLabels(String query) async {
      input!.value = query;
      input.dispatchEvent(web.Event('input'));
      await pumpEventQueue();
      final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
      return [
        for (var i = 0; i < rows.length; i++)
          (rows.item(i) as web.HTMLElement).querySelector('.shortcuts-dialog-command')?.textContent,
      ];
    }

    final modGLabels = await searchLabels('mod + g');
    expect(modGLabels, ['Find next']);
    expect(await searchLabels('cmd + g'), modGLabels);
    expect(await searchLabels('ctrl + g'), isMac ? isEmpty : ['Find next']);
    expect(await searchLabels('cmd + f'), ['Find']);
    expect(await searchLabels('shift + f3'), ['Find previous']);
    expect(await searchLabels('f'), isNot(contains('Delete line')));
  });

  test('does not match the f in shift when searching for an f key', () {
    const shiftK = ShortcutDefinition(label: 'Example', displayKey: 'Shift + K');
    const shiftF3 = ShortcutDefinition(label: 'Example', displayKey: 'Shift + F3');

    expect(ShortcutsDialog.matchesShortcut(shiftK, 'f'), isFalse);
    expect(ShortcutsDialog.matchesShortcut(shiftF3, 'f'), isTrue);
    expect(ShortcutsDialog.matchesShortcut(shiftK, 'shi'), isTrue);
  });

  test('distinguishes a plus key from a separator', () {
    const plus = ShortcutDefinition(label: 'Plus', displayKey: 'Alt + +');
    const minus = ShortcutDefinition(label: 'Minus', displayKey: 'Alt + -');

    expect(ShortcutsDialog.matchesShortcut(plus, 'Alt + +'), isTrue);
    expect(ShortcutsDialog.matchesShortcut(minus, 'Alt + +'), isFalse);
    expect(ShortcutsDialog.matchesShortcut(plus, '+'), isTrue);
    expect(ShortcutsDialog.matchesShortcut(minus, '+'), isFalse);
  });

  test('distinguishes Mac control from command shortcuts', () {
    const control = ShortcutDefinition(label: 'Control', displayKey: 'Ctrl + Space');
    const command = ShortcutDefinition(label: 'Command', displayKey: 'Mod + Space');

    expect(ShortcutsDialog.matchesShortcut(control, 'Ctrl + Space'), isTrue);
    expect(ShortcutsDialog.matchesShortcut(command, 'Cmd + Space'), isTrue);
    if (isMac) {
      expect(ShortcutsDialog.matchesShortcut(control, 'Cmd + Space'), isFalse);
      expect(ShortcutsDialog.matchesShortcut(command, 'Ctrl + Space'), isFalse);
    }
  });

  testClient('shows a focus indicator on the search input', (tester) async {
    tester.pumpComponent(
      div([
        Style(styles: ShortcutsDialog.styles),
        ShortcutsDialog(onClose: () {}),
      ]),
    );
    await pumpEventQueue();

    final input = web.document.querySelector('.shortcuts-dialog-search-input')! as web.HTMLInputElement;
    input.focus();
    expect(web.document.activeElement, equals(input));
    expect(web.window.getComputedStyle(input).outlineStyle, isNot('none'));
  });

  testClient('filters shortcuts by partial label query', (tester) async {
    tester.pumpComponent(ShortcutsDialog(onClose: () {}));

    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    input!.value = 'quick';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();

    final rows = web.document.querySelectorAll('.shortcuts-dialog-row');
    expect(rows.length, 1);
    final label = (rows.item(0) as web.HTMLElement).querySelector('.shortcuts-dialog-command')?.textContent;
    expect(label, 'Quick fix');
  });

  testClient('keeps dialog height constant regardless of search results', (tester) async {
    tester.pumpComponent(
      div([
        Style(styles: ShortcutsDialog.styles),
        ShortcutsDialog(onClose: () {}),
      ]),
    );
    await pumpEventQueue();

    final dialog = web.document.querySelector('.shortcuts-dialog') as web.HTMLElement?;
    final input = web.document.querySelector('.shortcuts-dialog-search-input') as web.HTMLInputElement?;
    expect(dialog, isNotNull);
    expect(input, isNotNull);

    final initialHeight = dialog!.getBoundingClientRect().height;
    expect(initialHeight, greaterThan(0));

    input!.value = 'quick';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();
    expect(web.document.querySelectorAll('.shortcuts-dialog-row').length, 1);
    expect(dialog.getBoundingClientRect().height, initialHeight);

    input.value = 'nonexistent_query';
    input.dispatchEvent(web.Event('input'));
    await pumpEventQueue();
    expect(web.document.querySelectorAll('.shortcuts-dialog-row').length, 0);
    expect(dialog.getBoundingClientRect().height, initialHeight);
  });

  group('ShortcutDefinition', () {
    test('resolves display keys and joins them in displayKey', () {
      const single = ShortcutDefinition(label: 'Single', displayKey: 'Mod + S');
      expect(single.displayKeys, ['Mod + S']);
      expect(single.displayKey, 'Mod + S');
      expect(single.resolvedDisplayKeys, [resolveDisplayKey('Mod + S')]);
      expect(single.resolvedDisplayKey, resolveDisplayKey('Mod + S'));

      const multiple = ShortcutDefinition.alternatives(
        label: 'Multiple',
        displayKeys: ['F3', 'Mod + G'],
      );
      expect(multiple.displayKeys, ['F3', 'Mod + G']);
      expect(multiple.displayKey, 'F3 or Mod + G');
      expect(multiple.resolvedDisplayKeys, ['F3', resolveDisplayKey('Mod + G')]);
      expect(multiple.resolvedDisplayKey, 'F3 or ${resolveDisplayKey('Mod + G')}');

      const altShortcut = ShortcutDefinition(label: 'Format', displayKey: 'Alt + Shift + F');
      expect(altShortcut.resolvedDisplayKeys, [resolveDisplayKey('Alt + Shift + F')]);
      expect(altShortcut.resolvedDisplayKey, resolveDisplayKey('Alt + Shift + F'));
    });

    test('resolves Alt to ⌥ on macOS and Alt on other platforms', () {
      expect(resolveDisplayKey('Alt + F', onMac: true), '⌥ + F');
      expect(resolveDisplayKey('Alt + F', onMac: false), 'Alt + F');
      expect(resolveDisplayKey('Alt + Shift + ↑ / ↓', onMac: true), '⌥ + Shift + ↑ / ↓');
      expect(resolveDisplayKey('Alt + Shift + ↑ / ↓', onMac: false), 'Alt + Shift + ↑ / ↓');
      expect(resolveDisplayKey('Mod + Alt + G', onMac: true), '⌘ + ⌥ + G');
      expect(resolveDisplayKey('Mod + Alt + G', onMac: false), 'Ctrl + Alt + G');
    });
  });
}
