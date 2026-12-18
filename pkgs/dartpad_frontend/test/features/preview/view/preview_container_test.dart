// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/app_styles.dart';
import 'package:dartpad_frontend/features/bottom_panel/models/console_entry.dart';
import 'package:dartpad_frontend/features/preview/components/device_mode_dropdown.dart';
import 'package:dartpad_frontend/features/preview/components/runtime_button.dart';
import 'package:dartpad_frontend/features/preview/models/device_mode.dart';
import 'package:dartpad_frontend/features/preview/models/preview_state.dart';
import 'package:dartpad_frontend/features/preview/models/run_mode.dart';
import 'package:dartpad_frontend/features/preview/view/preview_container.dart';
import 'package:dartpad_frontend/features/preview/view_models/preview_view_model.dart';
import 'package:dartpad_frontend/features/shared/app_event_bus.dart';
import 'package:dartpad_frontend/features/shared/components/button_group.dart';
import 'package:dartpad_frontend/features/shared/components/icon_button.dart' as dp;
import 'package:dartpad_frontend/features/shared/components/split_panel.dart';
import 'package:dartpad_frontend/features/shared/components/tooltip.dart';
import 'package:dartpad_frontend/features/shared/task_status.dart';
import 'package:dartpad_frontend/features/workspace/data/workspace_repository.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

import '../../../split_panel_fixture.dart';

import '../view_models/preview_view_model_test.dart'
    show FakePreviewSandbox, FakeWorkspaceResourceApi, fakeWorkspaceRepository;

class FakePreviewViewModel extends ChangeNotifier implements PreviewViewModel {
  @override
  final String entrypoint = 'lib/main.dart';

  @override
  final web.Element containerElement = web.document.createElement('div')..className = 'preview';

  @override
  PreviewState state = PreviewRunning('lib/main.dart');

  @override
  bool isRunning = true;

  @override
  RunMode previewMode = RunMode.flutter;

  @override
  bool canStart = false;

  @override
  bool canRun = true;

  @override
  bool canRestart = true;

  @override
  bool canHotReload = true;

  @override
  bool canStop = true;

  @override
  final List<ConsoleEntry> appLogs = [];

  int runCount = 0;

  @override
  Future<void> runCurrent({bool autoStart = false}) async => runCount++;

  void setRunning({required bool value}) {
    isRunning = value;
    canStart = !value;
    canRun = true;
    canRestart = value;
    canHotReload = value;
    canStop = value;
    state = value ? PreviewRunning('lib/main.dart') : PreviewInitial();
    notifyListeners();
  }

  @override
  Future<void> runCode(String activeFile, {RunMode? mode, bool autoStart = false}) async {}

  @override
  Future<void> restartCode() async {}

  @override
  Future<void> hotReloadCode() async {}

  @override
  Future<void> stopCode() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late FakePreviewViewModel preview;
  late TaskStatusController taskStatus;

  setUp(() {
    preview = FakePreviewViewModel();
    taskStatus = TaskStatusController();

    final style = web.document.createElement('style') as web.HTMLStyleElement;
    style.id = 'test-preview-style';
    style.textContent =
        '''
      .preview-container {
        display: flex;
        flex-direction: column;
        flex: 1;
        height: 100%;
      }
      .preview-content {
        flex: 1;
        width: 100%;
        height: 100%;
      }
      ${PreviewContainer.styles.map((rule) => rule.toCss()).join('\n')}
      ${RuntimeButton.styles.map((rule) => rule.toCss()).join('\n')}
    ''';
    web.document.head!.appendChild(style);
  });

  tearDown(() {
    web.document.getElementById('test-preview-style')?.remove();
    taskStatus.dispose();
    preview.dispose();
  });

  Component buildContainer({
    FakePreviewViewModel? customPreview,
    String width = '1000px',
    String height = '1000px',
    DeviceMode initialDeviceMode = DeviceMode.mobile,
  }) {
    return div(
      key: ValueKey(
        'container-$width-$height-${customPreview?.previewMode ?? preview.previewMode}-${initialDeviceMode.name}',
      ),
      attributes: {
        'style': 'display: flex; flex-direction: column; width: $width; height: $height;',
      },
      [
        PreviewContainer(
          preview: customPreview ?? preview,
          taskStatus: taskStatus,
          activeFile: 'lib/main.dart',
          onOpenConsole: () {},
          initialDeviceMode: initialDeviceMode,
        ),
      ],
    );
  }

  for (final mode in RunMode.values) {
    testClient('paused $mode preview shows Resume and invokes the Run action', (tester) {
      preview
        ..state = PreviewPaused()
        ..isRunning = false
        ..canStart = true
        ..previewMode = mode;
      tester.pumpComponent(buildContainer());
      final status = web.document.querySelector('.preview-paused')!;
      expect(status.textContent, contains('LSP and Preview paused'));
      final resume = status.querySelector('button[aria-label="Resume"]')! as web.HTMLButtonElement;
      expect(resume.disabled, isFalse);
      resume.click();
      expect(preview.runCount, 1);
    });
  }

  web.HTMLButtonElement? findRotateButton() {
    final buttons = web.document.querySelectorAll('.preview-controls .icon-button');
    for (var i = 0; i < buttons.length; i++) {
      final btn = buttons.item(i) as web.HTMLButtonElement;
      if (btn.textContent?.contains('screen_rotation') ?? false) {
        return btn;
      }
    }
    return null;
  }

  List<web.HTMLButtonElement> findRuntimeButtons() {
    final list = <web.HTMLButtonElement>[];
    final buttons = web.document.querySelectorAll('.preview-controls .runtime-button');
    for (var i = 0; i < buttons.length; i++) {
      list.add(buttons.item(i) as web.HTMLButtonElement);
    }
    return list;
  }

  web.HTMLButtonElement findDropdownTrigger() {
    return web.document.querySelector('.device-dropdown-trigger')! as web.HTMLButtonElement;
  }

  web.HTMLElement findDropdownLabel() {
    return web.document.querySelector('.device-dropdown-label')! as web.HTMLElement;
  }

  Future<void> selectDropdownOption(String title) async {
    final trigger = findDropdownTrigger();
    trigger.click();
    await pumpEventQueue();

    final items = web.document.querySelectorAll('.dropdown-menu-item');
    for (var i = 0; i < items.length; i++) {
      final item = items.item(i) as web.HTMLElement;
      if (item.textContent?.contains(title) ?? false) {
        item.click();
        await pumpEventQueue();
        return;
      }
    }
    throw StateError('Option "$title" not found in dropdown');
  }

  group('PreviewContainer – collapse button', () {
    testClient('does not render collapse button when not in a SplitPanel', (tester) {
      tester.pumpComponent(buildContainer());

      expect(web.document.querySelector('button[aria-label="Hide preview"]'), isNull);
    });

    testClient('renders collapse button when in SplitPanel', (tester) {
      tester.pumpComponent(
        SplitPanel(
          state: createSplitOwner(tester, const Split(0.5)),
          canCollapseRight: true,
          left: const div([]),
          right: PreviewContainer(
            preview: preview,
            taskStatus: taskStatus,
            activeFile: 'lib/main.dart',
            onOpenConsole: () {},
          ),
        ),
      );

      final button = web.document.querySelector('button[aria-label="Hide preview"]') as web.HTMLButtonElement?;
      expect(button, isNotNull);
      expect(button!.getAttribute('aria-label'), 'Hide preview');
    });

    testClient('renders preview-rail and keeps container mounted when collapsed in SplitPanel', (tester) {
      tester.pumpComponent(
        SplitPanel(
          state: createSplitOwner(tester, const RightCollapsed(0.7)),
          canCollapseRight: true,
          left: const div([]),
          right: PreviewContainer(
            preview: preview,
            taskStatus: taskStatus,
            activeFile: 'lib/main.dart',
            onOpenConsole: () {},
          ),
        ),
      );

      expect(web.document.querySelector('.preview-container.collapsed'), isNotNull);
      expect(web.document.querySelector('.preview-rail:not(.hidden)'), isNotNull);
      expect(web.document.querySelector('.preview-rail button'), isNotNull);
      expect(web.document.querySelector('.preview-toolbar.hidden'), isNotNull);
      expect(web.document.querySelector('.preview-content.collapsed'), isNotNull);
    });

    testClient('collapsing and expanding preserves containerElement in the DOM', (tester) async {
      final splitKey = GlobalStateKey<SplitPanelState>();
      tester.pumpComponent(
        withSplitOwner(
          tester,
          const Split(0.7),
          (state, onChanged) => SplitPanel(
            state: state,
            onStateChanged: onChanged,
            key: splitKey,
            canCollapseRight: true,
            left: const div([]),
            right: PreviewContainer(
              preview: preview,
              taskStatus: taskStatus,
              activeFile: 'lib/main.dart',
              onOpenConsole: () {},
            ),
          ),
        ),
      );

      final containerElement = preview.containerElement;
      expect(containerElement.isConnected, isTrue);

      // Collapse right panel
      splitKey.currentState!.collapseRight();
      await pumpEventQueue();

      expect(containerElement.isConnected, isTrue);
      expect(web.document.querySelector('.preview-container.collapsed'), isNotNull);

      // Expand right panel
      splitKey.currentState!.split();
      await pumpEventQueue();

      expect(containerElement.isConnected, isTrue);
      expect(web.document.querySelector('.preview-container:not(.collapsed)'), isNotNull);
    });
  });

  group('PreviewContainer – device mode & controls', () {
    testClient('responsive defaults update until a device mode is chosen manually', (tester) async {
      final initialMode = ValueNotifier(DeviceMode.mobile);
      addTearDown(() async {
        tester.binding.detachRootComponent();
        await pumpEventQueue();
        initialMode.dispose();
      });
      tester.pumpComponent(
        ValueListenableBuilder(
          listenable: initialMode,
          builder: (_, mode) => PreviewContainer(
            preview: preview,
            taskStatus: taskStatus,
            activeFile: 'lib/main.dart',
            onOpenConsole: () {},
            initialDeviceMode: mode,
          ),
        ),
      );
      expect(web.document.querySelector('.preview-content.mode-mobile'), isNotNull);
      initialMode.value = DeviceMode.current;
      await pumpEventQueue();
      expect(web.document.querySelector('.preview-content.mode-current'), isNotNull);

      await selectDropdownOption('Tablet');
      initialMode.value = DeviceMode.mobile;
      await pumpEventQueue();
      expect(web.document.querySelector('.preview-content.mode-tablet'), isNotNull);
    });

    testClient('defaults to mobile mode with rotation button visible', (tester) async {
      tester.pumpComponent(buildContainer());
      await pumpEventQueue();

      final trigger = findDropdownTrigger();
      expect(trigger.textContent, contains('Mobile'));
      expect(trigger.textContent, contains('smartphone'));

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      expect(content.className, contains('mode-mobile'));

      final rotateBtn = findRotateButton();
      expect(rotateBtn, isNotNull);
      expect(rotateBtn!.disabled, isFalse);
    });

    testClient('defaults to full size mode without rotation button when initialDeviceMode is current', (tester) async {
      tester.pumpComponent(buildContainer(initialDeviceMode: DeviceMode.current));
      await pumpEventQueue();

      final trigger = findDropdownTrigger();
      expect(trigger.textContent, contains('Full size'));
      expect(trigger.textContent, contains('devices'));

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      expect(content.className, contains('mode-current'));

      expect(findRotateButton(), isNull);
    });

    testClient('switches mode to tablet and updates CSS classes', (tester) async {
      tester.pumpComponent(buildContainer());
      await pumpEventQueue();

      await selectDropdownOption('Tablet');

      final trigger = findDropdownTrigger();
      expect(trigger.textContent, contains('Tablet'));
      expect(trigger.textContent, contains('tablet'));

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      expect(content.className, contains('mode-tablet'));

      final rotateBtn = findRotateButton();
      expect(rotateBtn, isNotNull);
      expect(rotateBtn!.disabled, isFalse);
    });

    testClient('switches mode to full size and removes rotation button', (tester) async {
      tester.pumpComponent(buildContainer());
      await pumpEventQueue();

      expect(findRotateButton(), isNotNull);

      await selectDropdownOption('Full size');

      final trigger = findDropdownTrigger();
      expect(trigger.textContent, contains('Full size'));
      expect(trigger.textContent, contains('devices'));

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      expect(content.className, contains('mode-current'));

      expect(findRotateButton(), isNull);
    });

    testClient('toggles orientation and resets rotation when switching mode', (tester) async {
      tester.pumpComponent(buildContainer());
      await pumpEventQueue();

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      final rotateBtn = findRotateButton()!;

      // Initial mobile dimensions
      expect(content.style.getPropertyValue('--device-width'), '390px');
      expect(content.style.getPropertyValue('--device-height'), '846px');

      // Rotate to landscape
      rotateBtn.click();
      await pumpEventQueue();

      expect(content.style.getPropertyValue('--device-width'), '846px');
      expect(content.style.getPropertyValue('--device-height'), '390px');

      // Switching to tablet resets orientation back to default (portrait for tablet: 760x576)
      await selectDropdownOption('Tablet');

      expect(content.style.getPropertyValue('--device-width'), '760px');
      expect(content.style.getPropertyValue('--device-height'), '576px');
    });

    testClient('removes device CSS variables in full size mode', (tester) async {
      tester.pumpComponent(buildContainer());
      await pumpEventQueue();

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      expect(content.style.getPropertyValue('--device-width'), '390px');

      await selectDropdownOption('Full size');

      expect(content.style.getPropertyValue('--device-width'), isEmpty);
      expect(content.style.getPropertyValue('--device-height'), isEmpty);
      expect(content.style.getPropertyValue('--device-scale'), isEmpty);
    });

    testClient('calculates downscaling when container is smaller than device dimensions', (tester) async {
      // 390px width device in a 200px wide container
      tester.pumpComponent(buildContainer(width: '200px', height: '500px'));
      await pumpEventQueue();

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      final scaleStr = content.style.getPropertyValue('--device-scale');
      expect(scaleStr, isNotEmpty);

      final scale = double.parse(scaleStr);
      expect(scale, lessThan(1.0));
      expect(scale, greaterThan(0.0));
    });

    testClient('disables dropdown and rotate button when preview is stopped', (tester) async {
      preview.setRunning(value: false);

      tester.pumpComponent(buildContainer());
      await pumpEventQueue();

      final trigger = findDropdownTrigger();
      expect(trigger.className, contains('disabled'));
      expect(trigger.getAttribute('disabled'), 'true');

      // Clicking trigger does not open menu
      trigger.click();
      await pumpEventQueue();
      expect(web.document.querySelector('.dropdown-menu-panel'), isNull);

      final rotateBtn = findRotateButton()!;
      expect(rotateBtn.disabled, isTrue);

      final content = web.document.querySelector('.preview-content') as web.HTMLElement;
      expect(content.className, contains('status-stopped'));
    });

    testClient('mounts and unmounts cleanly without errors', (tester) async {
      final showContainer = ValueNotifier(true);

      tester.pumpComponent(
        ListenableBuilder(
          listenable: showContainer,
          builder: (context) => showContainer.value ? buildContainer() : const Component.fragment([]),
        ),
      );
      await pumpEventQueue();

      expect(web.document.querySelector('.preview-container'), isNotNull);

      showContainer.value = false;
      await pumpEventQueue();

      expect(web.document.querySelector('.preview-container'), isNull);
    });
  });

  testClient('renders runtime buttons with icons and labels', (tester) async {
    tester.pumpComponent(buildContainer());
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    expect(buttons, hasLength(3));

    // Running mode shows Reload first, Restart second, Stop third
    expect(buttons[0].querySelector('.runtime-button-label')?.textContent, 'Reload');
    expect(buttons[0].textContent, contains('bolt'));

    expect(buttons[1].querySelector('.runtime-button-label')?.textContent, 'Restart');
    expect(buttons[1].textContent, contains('restart_alt'));

    expect(buttons[2].querySelector('.runtime-button-label')?.textContent, 'Stop');
    expect(buttons[2].textContent, contains('stop'));
  });

  testClient('shows Run button when preview is stopped', (tester) async {
    preview.setRunning(value: false);
    tester.pumpComponent(buildContainer());
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    expect(buttons, hasLength(3));

    expect(buttons[0].querySelector('.runtime-button-label')?.textContent, 'Run');
    expect(buttons[0].textContent, contains('play_arrow'));

    expect(buttons[1].querySelector('.runtime-button-label')?.textContent, 'Restart');
    expect(buttons[1].textContent, contains('restart_alt'));

    expect(buttons[2].querySelector('.runtime-button-label')?.textContent, 'Stop');
    expect(buttons[2].textContent, contains('stop'));
  });

  testClient('styles preview toolbar buttons with toolbar background, border color, and icon colors', (
    tester,
  ) async {
    final previousTheme = web.document.documentElement!.getAttribute('data-theme');
    addTearDown(() {
      if (previousTheme == null) {
        web.document.documentElement!.removeAttribute('data-theme');
      } else {
        web.document.documentElement!.setAttribute('data-theme', previousTheme);
      }
    });

    tester.pumpComponent(
      div([
        Style(
          styles: [
            ...appStyles,
            ...ButtonGroup.styles,
            ...DeviceModeDropdown.styles,
            ...dp.IconButton.styles,
            ...PreviewContainer.styles,
            ...RuntimeButton.styles,
          ],
        ),
        buildContainer(),
      ]),
    );
    await pumpEventQueue();

    final toolbar = web.document.querySelector('.preview-toolbar')! as web.HTMLElement;
    final buttonGroups = web.document.querySelectorAll('.preview-toolbar .button-group');
    expect(buttonGroups.length, 2);

    for (final (theme, expectedOnSurface) in [
      ('dark', 'rgb(255, 255, 255)'),
      ('light', 'rgb(0, 0, 0)'),
    ]) {
      web.document.documentElement!.setAttribute('data-theme', theme);
      final toolbarBg = web.window.getComputedStyle(toolbar).backgroundColor;
      // The toolbar's bottom border uses the plain border color, which the
      // button group outline and separators share in both themes.
      final borderColor = web.window.getComputedStyle(toolbar).borderBottomColor;

      for (var i = 0; i < buttonGroups.length; i++) {
        final group = buttonGroups.item(i)! as web.HTMLElement;
        final groupStyle = web.window.getComputedStyle(group);
        expect(groupStyle.backgroundColor, toolbarBg);
        expect(groupStyle.borderTopColor, borderColor);
        expect(groupStyle.borderRightColor, borderColor);
        expect(groupStyle.borderBottomColor, borderColor);
        expect(groupStyle.borderLeftColor, borderColor);

        final firstChild = group.firstElementChild! as web.HTMLElement;
        expect(web.window.getComputedStyle(firstChild).borderRightColor, borderColor);
      }

      // Running state: Reload (golden orange-yellow), Restart (default on-surface), Stop (dark red).
      preview.setRunning(value: true);
      await pumpEventQueue();
      final runningButtons = findRuntimeButtons();
      expect(
        web.window.getComputedStyle(runningButtons[0].querySelector('.runtime-button-icon')!).color,
        'rgb(229, 165, 10)',
      );
      expect(
        web.window.getComputedStyle(runningButtons[1].querySelector('.runtime-button-icon')!).color,
        expectedOnSurface,
      );
      expect(
        web.window.getComputedStyle(runningButtons[2].querySelector('.runtime-button-icon')!).color,
        'rgb(211, 47, 47)',
      );
      expect(
        web.window.getComputedStyle(runningButtons[0].querySelector('.runtime-button-label')!).color,
        expectedOnSurface,
      );

      // Stopped state: Run/play (green).
      preview.setRunning(value: false);
      await pumpEventQueue();
      final stoppedButtons = findRuntimeButtons();
      expect(
        web.window.getComputedStyle(stoppedButtons[0].querySelector('.runtime-button-icon')!).color,
        'rgb(76, 175, 80)',
      );
    }

    // Toolbar matches `paneHeaderHeight` (38px, including its bottom border), with the 28px button groups (24px
    // buttons plus a 2px outline) centered vertically in the 36px above the 2px border.
    final toolbarRect = toolbar.getBoundingClientRect();
    expect(toolbarRect.height, 38);
    for (var i = 0; i < buttonGroups.length; i++) {
      final groupRect = (buttonGroups.item(i)! as web.HTMLElement).getBoundingClientRect();
      expect(groupRect.height, 28);
      expect(groupRect.top - toolbarRect.top, 4);
      expect(toolbarRect.bottom - 2 - groupRect.bottom, 4);
    }

    // Device mode and rotate icons are sized down optically relative to runtime icons.
    final deviceIcon = findDropdownTrigger().querySelector('.material-symbols-outlined')!;
    expect(web.window.getComputedStyle(deviceIcon).fontSize, '15px');
    final rotateIcon = findRotateButton()!.querySelector('.material-symbols-outlined')!;
    expect(web.window.getComputedStyle(rotateIcon).fontSize, '15px');
  });

  testClient('hovering the last runtime button preserves its border radius, border, and width', (tester) async {
    Tooltip.resetCooldown();
    tester.pumpComponent(
      div([
        Style(
          styles: [
            ...appStyles,
            ...ButtonGroup.styles,
            ...DeviceModeDropdown.styles,
            ...dp.IconButton.styles,
            ...PreviewContainer.styles,
            ...RuntimeButton.styles,
            ...Tooltip.styles,
          ],
        ),
        buildContainer(),
      ]),
    );
    await pumpEventQueue();

    final stopButton = findRuntimeButtons().last;
    final styleBefore = web.window.getComputedStyle(stopButton);
    final topRightBefore = styleBefore.borderTopRightRadius;
    final bottomRightBefore = styleBefore.borderBottomRightRadius;
    final borderRightBefore = styleBefore.borderRightWidth;
    final widthBefore = stopButton.getBoundingClientRect().width;
    expect(topRightBefore, '4px');
    expect(bottomRightBefore, '4px');
    expect(borderRightBefore, '0px');

    stopButton.dispatchEvent(web.PointerEvent('pointerenter', web.PointerEventInit(pointerType: 'mouse')));
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await pumpEventQueue();

    final tooltip = web.document.querySelector('.custom-tooltip');
    expect(tooltip, isNotNull);

    final styleAfter = web.window.getComputedStyle(stopButton);
    expect(styleAfter.borderTopRightRadius, topRightBefore);
    expect(styleAfter.borderBottomRightRadius, bottomRightBefore);
    expect(styleAfter.borderRightWidth, borderRightBefore);
    expect(stopButton.getBoundingClientRect().width, widthBefore);

    final tooltipStyle = web.window.getComputedStyle(tooltip!);
    expect(tooltipStyle.borderTopWidth, '1px');
    expect(tooltipStyle.borderRightWidth, '1px');
    expect(tooltipStyle.borderBottomWidth, '1px');
    expect(tooltipStyle.borderLeftWidth, '1px');
    expect(tooltipStyle.borderTopLeftRadius, '4px');
    expect(tooltipStyle.borderTopRightRadius, '4px');
  });

  testClient('hides all button and dropdown labels in narrow Flutter toolbar (< 270px)', (tester) async {
    tester.pumpComponent(buildContainer(width: '250px'));
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    for (final btn in buttons) {
      final label = btn.querySelector('.runtime-button-label') as web.HTMLElement;
      expect(web.window.getComputedStyle(label).display, 'none');
    }
    expect(web.window.getComputedStyle(findDropdownLabel()).display, 'none');
  });

  testClient(
    'expands only the first button label while hiding dropdown label in Flutter toolbar (270px - 319px)',
    (tester) async {
      tester.pumpComponent(buildContainer(width: '280px'));
      await pumpEventQueue();

      final buttons = findRuntimeButtons();
      final firstLabel = buttons[0].querySelector('.runtime-button-label') as web.HTMLElement;
      final secondLabel = buttons[1].querySelector('.runtime-button-label') as web.HTMLElement;
      final thirdLabel = buttons[2].querySelector('.runtime-button-label') as web.HTMLElement;

      expect(web.window.getComputedStyle(firstLabel).display, isNot('none'));
      expect(web.window.getComputedStyle(secondLabel).display, 'none');
      expect(web.window.getComputedStyle(thirdLabel).display, 'none');
      expect(web.window.getComputedStyle(findDropdownLabel()).display, 'none');
    },
  );

  testClient('expands dropdown label and first button in medium-wide Flutter toolbar (320px - 409px)', (tester) async {
    tester.pumpComponent(buildContainer(width: '340px'));
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    final firstLabel = buttons[0].querySelector('.runtime-button-label') as web.HTMLElement;
    final secondLabel = buttons[1].querySelector('.runtime-button-label') as web.HTMLElement;
    final thirdLabel = buttons[2].querySelector('.runtime-button-label') as web.HTMLElement;

    expect(web.window.getComputedStyle(firstLabel).display, isNot('none'));
    expect(web.window.getComputedStyle(secondLabel).display, 'none');
    expect(web.window.getComputedStyle(thirdLabel).display, 'none');
    expect(web.window.getComputedStyle(findDropdownLabel()).display, isNot('none'));
  });

  testClient('expands all button labels and dropdown label in wide Flutter toolbar (>= 410px)', (tester) async {
    tester.pumpComponent(buildContainer(width: '420px'));
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    for (final btn in buttons) {
      final label = btn.querySelector('.runtime-button-label') as web.HTMLElement;
      expect(web.window.getComputedStyle(label).display, isNot('none'));
    }
    expect(web.window.getComputedStyle(findDropdownLabel()).display, isNot('none'));
  });

  testClient('hides all button labels in narrow Dart toolbar (< 180px)', (tester) async {
    final dartPreview = FakePreviewViewModel()..previewMode = RunMode.console;
    tester.pumpComponent(buildContainer(customPreview: dartPreview, width: '140px'));
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    for (final btn in buttons) {
      final label = btn.querySelector('.runtime-button-label') as web.HTMLElement;
      expect(web.window.getComputedStyle(label).display, 'none');
    }
    tester.binding.detachRootComponent();
    await pumpEventQueue();
    dartPreview.dispose();
  });

  testClient('expands only the first button in medium Dart toolbar (180px - 269px)', (tester) async {
    final dartPreview = FakePreviewViewModel()..previewMode = RunMode.console;
    tester.pumpComponent(buildContainer(customPreview: dartPreview, width: '200px'));
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    final firstLabel = buttons[0].querySelector('.runtime-button-label') as web.HTMLElement;
    final secondLabel = buttons[1].querySelector('.runtime-button-label') as web.HTMLElement;

    expect(web.window.getComputedStyle(firstLabel).display, isNot('none'));
    expect(web.window.getComputedStyle(secondLabel).display, 'none');
    tester.binding.detachRootComponent();
    await pumpEventQueue();
    dartPreview.dispose();
  });

  testClient('expands all buttons in wide Dart toolbar (>= 270px)', (tester) async {
    final dartPreview = FakePreviewViewModel()..previewMode = RunMode.console;
    tester.pumpComponent(buildContainer(customPreview: dartPreview, width: '300px'));
    await pumpEventQueue();

    final buttons = findRuntimeButtons();
    for (final btn in buttons) {
      final label = btn.querySelector('.runtime-button-label') as web.HTMLElement;
      expect(web.window.getComputedStyle(label).display, isNot('none'));
    }
    tester.binding.detachRootComponent();
    await pumpEventQueue();
    dartPreview.dispose();
  });

  group('runtime controls', () {
    late AppEventBus events;
    late WorkspaceRepository repository;
    late FakePreviewSandbox sandbox;
    late PreviewViewModel preview;

    setUp(() {
      events = AppEventBus();
      repository = fakeWorkspaceRepository(events, FakeWorkspaceResourceApi());
      sandbox = FakePreviewSandbox();
      preview = PreviewViewModel(
        initialMode: RunMode.flutter,
        initialEntrypoint: 'lib/main.dart',
        workspaceRepository: repository,
        eventBus: events,
        createSandbox: (_, {required assetBaseUrl}) async => sandbox,
      );
    });

    tearDown(() async {
      preview.dispose();
      repository.taskStatus.dispose();
      await events.dispose();
    });

    Component buildPreview() => ListenableBuilder(
      listenable: preview,
      builder: (_) => PreviewContainer(
        preview: preview,
        taskStatus: repository.taskStatus,
        activeFile: 'lib/main.dart',
        onOpenConsole: () {},
      ),
    );

    web.HTMLButtonElement? button(String label) =>
        web.document.querySelector('.preview-toolbar [aria-label="$label"]') as web.HTMLButtonElement?;

    testClient('injected snippets switch output between Dart and Flutter after saving edits', (tester) async {
      preview.dispose();
      await preview.closed;
      repository.taskStatus.dispose();
      final api = MemoryWorkspaceResourceApi();
      addTearDown(api.dispose);
      await api.writeFileFromText('pubspec.yaml', 'name: example\ndependencies:\n  flutter:\n    sdk: flutter\n');
      repository = fakeWorkspaceRepository(events, api);
      var source = "void main() { print('Salad'); }";
      final sandboxes = <FakePreviewSandbox>[];
      preview = PreviewViewModel(
        initialMode: RunMode.flutter,
        initialEntrypoint: 'lib/main.dart',
        workspaceRepository: repository,
        eventBus: events,
        onSaveAll: () => api.writeFileFromText('lib/main.dart', source),
        createSandbox: (container, {required assetBaseUrl}) async {
          final next = FakePreviewSandbox();
          next.onRun = () async => next.consoleController.add('Salad');
          sandboxes.add(next);
          return next;
        },
      );
      preview.useInjectedSource(source);
      tester.pumpComponent(buildPreview());

      await preview.runCurrent();
      await pumpEventQueue();
      expect(sandboxes.last.mode, 'console');
      expect(web.document.querySelector('.console-panel')?.textContent, contains('Salad'));
      expect(web.window.getComputedStyle(preview.containerElement).visibility, 'hidden');
      expect(button('Reload'), isNull);

      source = "import 'package:flutter/widgets.dart';\nvoid main() => runApp(const SizedBox());";
      await preview.runCurrent();
      await pumpEventQueue();
      expect(sandboxes.first.disposeCount, 1);
      expect(sandboxes.last.mode, 'flutter');
      expect(web.document.querySelector('.console-panel'), isNull);
      expect(web.window.getComputedStyle(preview.containerElement).visibility, 'visible');
      expect(button('Reload'), isNotNull);

      source = "void main() { print('Salad'); }";
      await preview.runCurrent();
      await pumpEventQueue();
      expect(sandboxes[1].disposeCount, 1);
      expect(sandboxes.last.mode, 'console');
      expect(web.document.querySelector('.console-panel')?.textContent, contains('Salad'));
      expect(web.window.getComputedStyle(preview.containerElement).visibility, 'hidden');
    });

    testClient('Dart hides Hot Reload and restores Run immediately after launch', (tester) async {
      await preview.runCode('lib/main.dart', mode: RunMode.console);
      tester.pumpComponent(buildPreview());

      expect(button('Reload'), isNull);
      expect(button('Restart'), isNull);
      expect(button('Run')?.disabled, isFalse);
      expect(button('Stop')?.disabled, isTrue);

      sandbox.consoleController.add('timer is still running');
      await pumpEventQueue();

      expect(web.document.querySelector('.console-panel')?.textContent, contains('timer is still running'));
      expect(button('Run')?.disabled, isFalse);
      expect(button('Stop')?.disabled, isTrue);
      expect(sandbox.disposeCount, 0);
    });

    testClient('Flutter keeps Hot Reload and running controls after launch', (tester) async {
      await preview.runCode('examples/counter/lib/main.dart', mode: RunMode.flutter);
      tester.pumpComponent(buildPreview());

      expect(button('Reload')?.disabled, isFalse);
      expect(button('Restart')?.disabled, isFalse);
      expect(button('Stop')?.disabled, isFalse);
      expect(button('Run'), isNull);

      button('Restart')!.click();
      await pumpEventQueue();
      expect(sandbox.hotRestartCount, 1);
      expect(sandbox.disposeCount, 0);
      expect(sandbox.path, 'examples/counter/lib/main.dart');
    });
  });
}
