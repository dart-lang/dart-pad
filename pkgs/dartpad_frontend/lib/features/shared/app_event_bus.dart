// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

/// Lightweight, broadcast-based event bus for decoupled communication
/// between application components.
final class AppEventBus {
  final StreamController<AppEvent> _controller = StreamController<AppEvent>.broadcast();
  bool _disposed = false;

  Stream<T> on<T extends AppEvent>() => _controller.stream.where((event) => event is T).cast<T>();

  void dispatch(AppEvent event) {
    if (_disposed) {
      return;
    }
    _controller.add(event);
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await _controller.close();
  }
}

/// Base type for all events dispatched through the [AppEventBus].
class AppEvent {
  const AppEvent();
}
