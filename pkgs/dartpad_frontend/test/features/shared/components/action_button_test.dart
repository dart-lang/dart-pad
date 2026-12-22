// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'package:dartpad_frontend/features/shared/components/action_button.dart';
import 'package:dartpad_frontend/features/shared/components/command_palette_actions.dart';
import 'package:dartpad_frontend/features/shared/components/shortcut_definitions.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

void main() {
  CommandPaletteAction createAction({
    String label = 'Test action',
    String description = 'A test action',
    String? icon,
    ShortcutDefinition? shortcut,
    bool Function(CommandContext)? isEnabled,
    Future<void> Function(CommandContext)? onExecute,
  }) => CommandPaletteAction(
    label: label,
    description: description,
    icon: icon,
    shortcut: shortcut,
    isEnabled: isEnabled ?? (_) => true,
    onExecute: onExecute ?? (_) {},
  );

  testClient('renders an enabled action button with its configured label', (tester) {
    tester.pumpComponent(ActionButton(action: createAction(), context: const CommandContext()));

    final button = web.document.querySelector('button')! as web.HTMLButtonElement;
    expect(button.disabled, isFalse);
    expect(button.textContent, contains('Test action'));
    expect(button.getAttribute('aria-label'), 'Test action');
  });

  testClient('renders a disabled action button when the action is unavailable', (tester) {
    tester.pumpComponent(
      ActionButton(
        action: createAction(isEnabled: (_) => false),
        context: const CommandContext(),
      ),
    );

    expect((web.document.querySelector('button')! as web.HTMLButtonElement).disabled, isTrue);
  });

  testClient('executes the action with the current context on click', (tester) async {
    final commandContext = const CommandContext(projectDir: 'packages/example');
    CommandContext? receivedContext;
    tester.pumpComponent(
      ActionButton(
        action: createAction(
          onExecute: (context) async {
            receivedContext = context;
          },
        ),
        context: commandContext,
      ),
    );

    (web.document.querySelector('button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(receivedContext, same(commandContext));
  });

  testClient('renders an optional icon and action description in the tooltip', (tester) {
    tester.pumpComponent(
      ActionButton(
        action: createAction(icon: 'download'),
        context: const CommandContext(),
      ),
    );

    final button = web.document.querySelector('button')!;
    expect(button.querySelector('.material-symbols-outlined')?.textContent, 'download');
    expect(button.getAttribute('title'), 'A test action');
  });

  testClient('adds the configured keyboard shortcut to the tooltip', (tester) {
    tester.pumpComponent(
      ActionButton(
        action: createAction(shortcut: ShortcutDefinition.save),
        context: const CommandContext(),
      ),
    );

    final title = web.document.querySelector('button')!.getAttribute('title')!;
    expect(title, 'A test action - (${ShortcutDefinition.save.resolvedDisplayKey})');
  });

  testClient('works without an icon or shortcut', (tester) {
    tester.pumpComponent(ActionButton(action: createAction(), context: const CommandContext()));

    final button = web.document.querySelector('button')!;
    expect(button.querySelector('.material-symbols-outlined'), isNull);
    expect(button.getAttribute('title'), 'A test action');
  });

  testClient('updates enabled state when the parent supplies a changed context', (tester) async {
    final context = ValueNotifier(const CommandContext());
    addTearDown(context.dispose);
    tester.pumpComponent(
      ListenableBuilder(
        listenable: context,
        builder: (_) => ActionButton(
          action: createAction(isEnabled: (context) => context.projectDir.isNotEmpty),
          context: context.value,
        ),
      ),
    );

    expect((web.document.querySelector('button')! as web.HTMLButtonElement).disabled, isTrue);

    context.value = const CommandContext(projectDir: 'packages/example');
    await pumpEventQueue();

    expect((web.document.querySelector('button')! as web.HTMLButtonElement).disabled, isFalse);
  });

  testClient('does not execute a disabled action', (tester) async {
    var executed = false;
    tester.pumpComponent(
      ActionButton(
        action: createAction(
          isEnabled: (_) => false,
          onExecute: (_) async {
            executed = true;
          },
        ),
        context: const CommandContext(),
      ),
    );

    (web.document.querySelector('button')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(executed, isFalse);
  });
}
