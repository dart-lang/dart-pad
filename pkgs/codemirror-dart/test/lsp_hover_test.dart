// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:codemirror_dart/codemirror_dart.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'browser_test_utils.dart';

void main() {
  late EditorView view;

  setUpAll(verifyCodeMirrorBundleLoaded);

  setUp(() async {
    late CodeMirrorLspClient client;
    client = CodeMirrorLspClient(
      (message) {
        final request = jsonDecode(message) as Map<String, Object?>;
        if (!request.containsKey('id')) {
          return;
        }
        final result = switch (request['method']) {
          'initialize' => {
            'capabilities': {'hoverProvider': true},
          },
          'textDocument/hover' => {
            'contents': {'kind': 'markdown', 'value': List.filled(40, 'docs').join('\n\n')},
          },
          _ => null,
        };
        scheduleMicrotask(
          () => client.receiveFromServer(jsonEncode({'jsonrpc': '2.0', 'id': request['id'], 'result': result})),
        );
      },
      'file:///workspace',
      onDisplayFile: (_) async {},
      onWorkspaceEdit: (_) async {},
      language: dartLanguage(),
    );
    final parent = web.HTMLDivElement()..style.width = '320px';
    web.document.body!.append(parent);
    view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(
          EditorStateConfig(
            doc: List.filled(50, 'int value = 0;').join('\n').toJS,
            extensions: [client.createExtension('file:///workspace/main.dart')].toJS,
          ),
        ),
      ),
    );
    view.dom.style.height = '120px';

    addTearDown(() async {
      view.destroy();
      parent.remove();
      await client.dispose();
    });

    final rect = view.coordsAtPos(5)!;
    view.contentDOM.dispatchEvent(
      web.MouseEvent(
        'mousemove',
        web.MouseEventInit(
          bubbles: true,
          clientX: ((rect.left + rect.right) / 2).round(),
          clientY: ((rect.top + rect.bottom) / 2).round(),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(hoverTooltip(view), isNotNull);
  });

  test('scrolling the editor closes the hover tooltip', () async {
    view.scrollDOM.scrollTop = 40;
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(hoverTooltip(view), isNull);
  });

  test('hover shows again once scrolling stops with the pointer resting on text', () async {
    view.scrollDOM.scrollTop = 40;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(hoverTooltip(view), isNull);

    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(hoverTooltip(view), isNotNull);
  });

  test('restoring the hover does not dispatch a DOM mousemove', () async {
    var mouseMoves = 0;
    final listener = ((web.Event _) => mouseMoves++).toJS;
    web.document.addEventListener('mousemove', listener, true.toJS);
    addTearDown(() => web.document.removeEventListener('mousemove', listener, true.toJS));

    view.scrollDOM.scrollTop = 40;
    await Future<void>.delayed(const Duration(milliseconds: 700));

    expect(hoverTooltip(view), isNotNull);
    expect(mouseMoves, 0);
  });

  test('scrolling inside the hover tooltip keeps it open', () async {
    final tooltip = hoverTooltip(view)!
      ..style.maxHeight = '40px'
      ..style.overflowY = 'auto';
    tooltip.scrollTop = 20;
    await Future<void>.delayed(const Duration(milliseconds: 100));

    expect(tooltip.scrollTop, greaterThan(0));
    expect(hoverTooltip(view), isNotNull);
  });
}

web.HTMLElement? hoverTooltip(EditorView view) => view.dom.querySelector('.cm-lsp-hover-tooltip') as web.HTMLElement?;
