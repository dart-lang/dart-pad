// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dartpad_frontend/features/shared/app_event_bus.dart';
import 'package:test/test.dart';

void main() {
  test('events remain strongly typed', () async {
    final events = AppEventBus();
    final typedEvents = events.on<_TypedEvent>().toList();

    events.dispatch(const AppEvent());
    events.dispatch(const _TypedEvent());
    await events.dispose();

    expect(await typedEvents, hasLength(1));
  });

  test('late events are ignored after dispose', () async {
    final events = AppEventBus();

    await events.dispose();
    events.dispatch(const _TypedEvent());
    await events.dispose();
  });
}

final class _TypedEvent extends AppEvent {
  const _TypedEvent();
}
