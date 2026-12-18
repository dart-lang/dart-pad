// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'package:dartpad_frontend/app_styles.dart';
import 'package:dartpad_frontend/features/shared/components/app_bar.dart';
import 'package:dartpad_frontend/features/shared/components/icon_button.dart' as dp;
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/panel_defaults.dart';
import 'package:dartpad_frontend/features/shared/panel_layout_controller.dart';
import 'package:dartpad_frontend/features/shared/workspace_mode.dart';
import 'package:dartpad_frontend/features/startup/examples.g.dart';
import 'package:dartpad_frontend/features/workspace/workspace_layout.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

void main() {
  testClient('disables example menu and export item while workspace initialization is pending', (tester) async {
    tester.pumpComponent(const AppBar());

    final newButton = web.document.querySelector('[aria-label="New"]')! as web.HTMLButtonElement;
    expect(newButton.disabled, isTrue);

    final moreButton = web.document.querySelector('[aria-label="More options"]')! as web.HTMLButtonElement;
    moreButton.click();
    await pumpEventQueue();
    final items = web.document.querySelectorAll('nav.dropdown-menu .dropdown-menu-item');
    final exportItem = items.item(items.length - 1)! as web.HTMLButtonElement;
    expect(exportItem.textContent, 'Export Project');
    expect(exportItem.disabled, isTrue);
    exportItem.click();
    await pumpEventQueue();
    expect(web.document.querySelector('nav.dropdown-menu'), isNotNull);
  });

  for (final isSmallScreen in [false, true]) {
    testClient('exports from the last overflow menu item (small screen: $isSmallScreen)', (tester) async {
      var exportClicks = 0;
      tester.pumpComponent(
        AppBar(isSmallScreen: isSmallScreen, onExportArchive: () => exportClicks++),
      );

      expect(web.document.querySelector('[aria-label="Export"]'), isNull);
      final moreButton = web.document.querySelector('[aria-label="More options"]')! as web.HTMLButtonElement;
      moreButton.click();
      await pumpEventQueue();

      final items = web.document.querySelectorAll('nav.dropdown-menu .dropdown-menu-item');
      final exportItem = items.item(items.length - 1)! as web.HTMLButtonElement;
      expect(exportItem.textContent, 'Export Project');
      expect(exportItem.disabled, isFalse);
      exportItem.click();
      await pumpEventQueue();
      expect(exportClicks, 1);
      expect(web.document.querySelector('nav.dropdown-menu'), isNull);
    });
  }

  testClient('renders beta ribbon, logo and DartPad title', (tester) {
    tester.pumpComponent(const AppBar());

    final ribbon = web.document.querySelector('.app-bar-preview-ribbon');
    expect(ribbon, isNotNull);
    expect(ribbon!.textContent, 'BETA');

    final logo = web.document.querySelector('.app-bar-logo') as web.HTMLImageElement?;
    expect(logo, isNotNull);
    expect(logo!.src, contains('images/dart-192.svg'));
    expect(logo.alt, 'Dart');

    final title = web.document.querySelector('.app-bar-title');
    expect(title, isNotNull);
    expect(title!.textContent, 'DartPad');
    expect(web.document.querySelector('.app-bar-divider'), isNull);
  });

  testClient('left-aligns New button with default file-tree pane splitter', (tester) {
    final panels = PanelLayoutController(mode: WorkspaceMode.standalone);
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      panels.dispose();
    });

    tester.pumpComponent(
      div(
        styles: Styles(display: .flex, width: 1200.px, height: 400.px, flexDirection: .column),
        [
          Style(styles: [...appStyles, ...AppBar.styles, ...WorkspaceLayout.styles, ...SplitPanelState.styles]),
          AppBar(onSelectExample: (_) {}),
          WorkspaceLayout(
            fileTree: const div([]),
            editor: const div([]),
            preview: const div([]),
            panels: panels,
            showOutput: false,
          ),
        ],
      ),
    );

    final shellLeft = web.document.querySelector('.app-bar')!.getBoundingClientRect().left;
    final newButtonLeft = web.document.querySelector('[aria-label="New"]')!.getBoundingClientRect().left;
    final fileTreeRight = web.document.querySelector('.file-tree-panel')!.getBoundingClientRect().right;
    final dragHandleLeft = web.document.querySelector('.drag-handle.horizontal')!.getBoundingClientRect().left;

    expect(newButtonLeft - shellLeft, fileTreeWidth);
    expect(newButtonLeft, fileTreeRight);
    // `.drag-handle.horizontal` has a -3px left margin and renders its visible bar at left: 3px.
    expect(newButtonLeft, dragHandleLeft + 3);
  });

  testClient('renders pure white buttons in dark mode', (tester) {
    final previousTheme = web.document.documentElement!.getAttribute('data-theme');
    web.document.documentElement!.setAttribute('data-theme', 'dark');
    addTearDown(() {
      if (previousTheme == null) {
        web.document.documentElement!.removeAttribute('data-theme');
      } else {
        web.document.documentElement!.setAttribute('data-theme', previousTheme);
      }
    });

    tester.pumpComponent(
      div([
        Style(styles: [...appStyles, ...AppBar.styles, ...dp.IconButton.styles]),
        AppBar(onSelectExample: (_) {}),
      ]),
    );

    const pureWhite = 'rgb(255, 255, 255)';
    for (final label in ['New', 'Theme Toggle', 'More options']) {
      final button = web.document.querySelector('[aria-label="$label"]')! as web.HTMLButtonElement;
      expect(web.window.getComputedStyle(button).color, pureWhite, reason: '$label button should be pure white');
    }

    for (final label in ['Theme Toggle', 'More options']) {
      final button = web.document.querySelector('[aria-label="$label"]')! as web.HTMLButtonElement;
      final style = web.window.getComputedStyle(button);
      expect(style.width, '36px', reason: '$label button should be 36px wide');
      expect(style.height, '36px', reason: '$label button should be 36px tall');
      expect(style.borderRadius, '50%', reason: '$label button should have a circular hover shape');
    }
  });

  testClient('opens New and selects Dart Snippet', (tester) async {
    String? selectedExampleId;
    tester.pumpComponent(
      AppBar(onSelectExample: (example) => selectedExampleId = example.id),
    );

    final newButton =
        web.document.querySelector(
              '[aria-label="New"]',
            )!
            as web.HTMLButtonElement;
    expect(newButton.disabled, isFalse);

    newButton.click();
    await pumpEventQueue();
    final items = web.document.querySelectorAll('.dropdown-menu-panel-left .dropdown-menu-item');
    expect(items.length, Examples.all.length);
    (items.item(0)! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(selectedExampleId, 'dart');
    expect(web.document.querySelector('.dropdown-menu-panel-left'), isNull);
  });

  testClient('opens New and selects Fibonacci with section dividers', (tester) async {
    String? selectedExampleId;
    tester.pumpComponent(
      AppBar(onSelectExample: (example) => selectedExampleId = example.id),
    );

    final newButton =
        web.document.querySelector(
              '[aria-label="New"]',
            )!
            as web.HTMLButtonElement;
    expect(newButton.disabled, isFalse);

    newButton.click();
    await pumpEventQueue();

    final dividers = web.document.querySelectorAll('.dropdown-menu-panel-left .dropdown-menu-divider');
    expect(dividers.length, 2);
    expect((dividers.item(0)! as web.HTMLElement).textContent, 'Dart');
    expect((dividers.item(1)! as web.HTMLElement).textContent, 'Flutter');

    final items = web.document.querySelectorAll('.dropdown-menu-panel-left .dropdown-menu-item');
    expect(items.length, Examples.all.length);
    (items.item(2)! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(selectedExampleId, 'fibonacci');
    expect(web.document.querySelector('.dropdown-menu-panel-left'), isNull);
  });

  testClient('opens overflow menu and renders nav.dropdown-menu with items', (tester) async {
    tester.pumpComponent(const AppBar());

    final moreButton =
        web.document.querySelector(
              '[aria-label="More options"]',
            )!
            as web.HTMLButtonElement;
    expect(moreButton.textContent, contains('more_vert'));
    final moreIcon = moreButton.querySelector('.material-symbols-outlined')! as web.HTMLElement;
    expect(moreIcon.style.fontSize, '24px');

    moreButton.click();
    await pumpEventQueue();

    final menu = web.document.querySelector('nav.dropdown-menu');
    expect(menu, isNotNull);

    final items = menu!.querySelectorAll('button.dropdown-menu-item');
    expect(items.length, 3);

    final firstItem = items.item(0)! as web.HTMLButtonElement;
    expect(firstItem.textContent, contains('Install SDK'));
    expect(firstItem.textContent, contains('launch'));

    final secondItem = items.item(1)! as web.HTMLButtonElement;
    expect(secondItem.textContent, contains('Sharing guide'));
    expect(secondItem.textContent, contains('launch'));
    expect((items.item(2)! as web.HTMLButtonElement).textContent, 'Export Project');

    // Clicking trigger closes menu
    moreButton.click();
    await pumpEventQueue();
    expect(web.document.querySelector('nav.dropdown-menu'), isNull);
  });

  testClient('opens overflow menu on small screens and includes Privacy notice and Feedback items', (tester) async {
    tester.pumpComponent(const AppBar(isSmallScreen: true));

    final moreButton =
        web.document.querySelector(
              '[aria-label="More options"]',
            )!
            as web.HTMLButtonElement;

    moreButton.click();
    await pumpEventQueue();

    final menu = web.document.querySelector('nav.dropdown-menu');
    expect(menu, isNotNull);

    final items = menu!.querySelectorAll('button.dropdown-menu-item');
    expect(items.length, 5);

    expect((items.item(0)! as web.HTMLButtonElement).textContent, contains('Install SDK'));
    expect((items.item(1)! as web.HTMLButtonElement).textContent, contains('Sharing guide'));
    expect((items.item(2)! as web.HTMLButtonElement).textContent, contains('Privacy notice'));
    expect((items.item(3)! as web.HTMLButtonElement).textContent, contains('Feedback'));
    expect((items.item(4)! as web.HTMLButtonElement).textContent, 'Export Project');
  });

  testClient('renders AppBar with button labels and without SmallScreenTabBar on large screens', (tester) {
    tester.pumpComponent(const AppBar());

    final labels = web.document.querySelectorAll('.app-bar-button-label');
    expect(
      [for (var i = 0; i < labels.length; i++) (labels.item(i)! as web.HTMLElement).textContent],
      ['New'],
    );

    final smallScreenTabBar = web.document.querySelector('.small-screen-tab-bar');
    expect(smallScreenTabBar, isNull);
  });

  testClient('uses the small layout before workspace tabs exist', (tester) {
    tester.pumpComponent(const AppBar(isSmallScreen: true));
    expect(web.document.querySelector('.app-bar'), isNotNull);
    expect(web.document.querySelector('.app-bar-button-label'), isNull);
    expect(web.document.querySelector('.small-screen-tab-bar'), isNull);

    expect(web.document.querySelector('[aria-label="Export"]'), isNull);
  });
}
