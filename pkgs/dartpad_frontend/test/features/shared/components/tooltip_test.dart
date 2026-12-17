// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';

import 'package:dartpad_frontend/features/shared/components/tooltip.dart';
import 'package:jaspr/dom.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

void main() {
  setUp(Tooltip.resetCooldown);

  testClient('renders child directly when message is null or empty', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        child: button([.text('Click me')]),
      ),
    );
    await pumpEventQueue();

    expect(web.document.querySelector('.custom-tooltip'), isNull);
    expect(web.document.querySelector('button'), isNotNull);
  });

  testClient('shows tooltip on pointer enter after waitDuration and hides on pointer leave', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        message: 'Helpful message',
        waitDuration: Duration(milliseconds: 200),
        cooldownDuration: Duration(milliseconds: 200),
        child: button([.text('Target')]),
      ),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLElement;
    expect(web.document.querySelector('.custom-tooltip'), isNull);

    target.dispatchEvent(web.PointerEvent('pointerenter', web.PointerEventInit(pointerType: 'mouse')));
    expect(web.document.querySelector('.custom-tooltip'), isNull);

    await Future<void>.delayed(const Duration(milliseconds: 250));
    await pumpEventQueue();

    final tooltip = web.document.querySelector('.custom-tooltip');
    expect(tooltip, isNotNull);
    expect(tooltip!.textContent, 'Helpful message');

    target.dispatchEvent(web.PointerEvent('pointerleave', web.PointerEventInit(pointerType: 'mouse')));
    await pumpEventQueue();
    expect(web.document.querySelector('.custom-tooltip'), isNull);
  });

  testClient('renders rich tooltip with title and description on newline', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        message: 'Main Title\nDetailed description line',
        waitDuration: Duration(milliseconds: 20),
        cooldownDuration: Duration(milliseconds: 50),
        child: button([.text('Target')]),
      ),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLElement;
    target.dispatchEvent(web.PointerEvent('pointerenter', web.PointerEventInit(pointerType: 'mouse')));

    await Future<void>.delayed(const Duration(milliseconds: 30));
    await pumpEventQueue();

    final tooltip = web.document.querySelector('.custom-tooltip.rich-tooltip');
    expect(tooltip, isNotNull);
    expect(tooltip!.querySelector('.tooltip-title')!.textContent, 'Main Title');
    expect(tooltip.querySelector('.tooltip-desc')!.textContent, 'Detailed description line');
  });

  for (final rich in [false, true]) {
    testClient('wraps long ${rich ? 'rich ' : ''}tooltip text within the viewport', (tester) async {
      final longText = 'long_filename_' * 40;
      final message = rich ? 'Entrypoint\n$longText' : longText;
      tester.pumpComponent(
        div([
          Style(styles: Tooltip.styles),
          Tooltip(
            message: message,
            waitDuration: const Duration(milliseconds: 20),
            child: const button([.text('Target')]),
          ),
        ]),
      );
      await pumpEventQueue();

      final target = web.document.querySelector('button')! as web.HTMLElement;
      target.dispatchEvent(web.PointerEvent('pointerenter', web.PointerEventInit(pointerType: 'mouse')));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await pumpEventQueue();

      final tooltip = web.document.querySelector('.custom-tooltip')! as web.HTMLElement;
      final rect = tooltip.getBoundingClientRect();
      expect(tooltip.textContent, message.replaceAll('\n', ''));
      expect(rect.left, greaterThanOrEqualTo(7));
      expect(rect.right, lessThanOrEqualTo(web.window.innerWidth - 7));
      expect(tooltip.scrollWidth, lessThanOrEqualTo(tooltip.clientWidth));
      expect(rect.height, greaterThan(28));
    });
  }

  testClient('shows immediately within cooldown window', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        message: 'First tooltip',
        waitDuration: Duration(milliseconds: 40),
        cooldownDuration: Duration(milliseconds: 200),
        child: button([.text('First')]),
      ),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLElement;
    target.dispatchEvent(web.PointerEvent('pointerenter', web.PointerEventInit(pointerType: 'mouse')));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await pumpEventQueue();

    expect(web.document.querySelector('.custom-tooltip'), isNotNull);

    target.dispatchEvent(web.PointerEvent('pointerleave', web.PointerEventInit(pointerType: 'mouse')));
    await pumpEventQueue();
    expect(web.document.querySelector('.custom-tooltip'), isNull);

    target.dispatchEvent(web.PointerEvent('pointerenter', web.PointerEventInit(pointerType: 'mouse')));
    await pumpEventQueue();
    expect(web.document.querySelector('.custom-tooltip'), isNotNull);
  });

  testClient('shows tooltip immediately on keyboard focus with ARIA attributes and hides on blur', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        message: 'Keyboard tooltip',
        waitDuration: Duration(milliseconds: 500),
        cooldownDuration: Duration(milliseconds: 200),
        child: button([.text('Target')]),
      ),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLButtonElement;
    expect(target.getAttribute('aria-describedby'), isNull);

    target.focus();
    await pumpEventQueue();

    final tooltip = web.document.querySelector('.custom-tooltip');
    expect(tooltip, isNotNull);
    expect(tooltip!.textContent, 'Keyboard tooltip');
    expect(tooltip.getAttribute('role'), 'tooltip');
    expect(tooltip.id, isNotEmpty);
    expect(target.getAttribute('aria-describedby'), tooltip.id);

    target.blur();
    await pumpEventQueue();

    expect(web.document.querySelector('.custom-tooltip'), isNull);
    expect(target.getAttribute('aria-describedby'), isNull);
  });

  testClient('hides tooltip on Escape while focused', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        message: 'Dismissible tooltip',
        child: button([.text('Target')]),
      ),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLButtonElement;
    target.focus();
    await pumpEventQueue();
    expect(web.document.querySelector('.custom-tooltip'), isNotNull);

    target.dispatchEvent(web.KeyboardEvent('keydown', web.KeyboardEventInit(key: 'Escape', bubbles: true)));
    await pumpEventQueue();

    expect(web.document.querySelector('.custom-tooltip'), isNull);
    expect(target.getAttribute('aria-describedby'), isNull);
  });

  testClient('does not show tooltip or aria-describedby on focus when message is empty', (tester) async {
    tester.pumpComponent(
      const Tooltip(
        message: '',
        child: button([.text('Target')]),
      ),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLButtonElement;
    target.focus();
    await pumpEventQueue();

    expect(web.document.querySelector('.custom-tooltip'), isNull);
    expect(target.getAttribute('aria-describedby'), isNull);
  });

  testClient('unmounting while focused with a visible tooltip does not throw', (tester) async {
    tester.pumpComponent(
      const div([
        Tooltip(
          message: 'Focused tooltip',
          child: button([.text('Target')]),
        ),
      ]),
    );
    await pumpEventQueue();

    final target = web.document.querySelector('button')! as web.HTMLButtonElement;
    target.focus();
    await pumpEventQueue();
    expect(web.document.querySelector('.custom-tooltip'), isNotNull);

    tester.binding.detachRootComponent();
    web.document.querySelector('div')!.remove();
    await pumpEventQueue();

    expect(web.document.querySelector('.custom-tooltip'), isNull);
  });
}
