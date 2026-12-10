// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:web/web.dart' as web;

/// Dispatches a synthetic keyboard event to CodeMirror's DOM element.
void dispatchEditorKey(
  CodeMirrorEditor editor, {
  required String key,
  required String code,
  bool ctrlKey = false,
  bool altKey = false,
  bool shiftKey = false,
  bool metaKey = false,
}) {
  editor.focus();
  final target = editor.view.contentDOM;
  final event = web.KeyboardEvent(
    'keydown',
    web.KeyboardEventInit(
      key: key,
      code: code,
      ctrlKey: ctrlKey,
      altKey: altKey,
      shiftKey: shiftKey,
      metaKey: metaKey,
      bubbles: true,
      cancelable: true,
    ),
  );
  target.dispatchEvent(event);
}
