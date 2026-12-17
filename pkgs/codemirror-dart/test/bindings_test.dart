// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:codemirror_dart/codemirror_dart.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

import 'browser_test_utils.dart';

void main() {
  setUpAll(verifyCodeMirrorBundleLoaded);

  test('bundle exposes every symbol used by the Dart bindings', () {
    const expectedExports = [
      'Compartment',
      'EditorSelection',
      'EditorState',
      'EditorView',
      'basicSetup',
      'indentUnit',
      'indentWithTab',
      'keymap',
      'lintGutter',
      'linter',
      'setDiagnostics',
      'LSPPlugin',
      'formatDocumentAsync',
      'startRenameAt',
      'dartpadTheme',
      'dartLanguage',
      'yaml',
      'markdown',
      'javascript',
      'html',
      'css',
      'json',
      'xml',
      'sass',
      'sql',
      'createLspClient',
      'gotoDefinitionOnClick',
      'diagnosticHoverToolbar',
      'forceSemanticTokensRefresh',
      'getRegisteredKeys',
      'extraKeymap',
      'formatKeymap',
      'renameKeymap',
      'jumpToDefinitionKeymap',
      'findReferencesKeymap',
    ];

    for (final name in expectedExports) {
      expect(
        codeMirrorNamespace.hasProperty(name.toJS).toDart,
        isTrue,
        reason: 'window._codemirror.$name is missing',
      );
    }
  });

  test('editor state and selection values round-trip through the bindings', () {
    final selection = EditorSelection.create(
      <SelectionRange>[
        EditorSelection.range(1, 4),
        EditorSelection.cursor(7),
      ].toJS,
      1,
    );
    final state = EditorState.create(
      EditorStateConfig(doc: 'one\ntwo'.toJS, selection: selection),
    );

    expect(selection.ranges.toDart, hasLength(2));
    final firstRange = selection.ranges.toDart.first;
    expect(firstRange.anchor, 1);
    expect(firstRange.head, 4);
    expect(firstRange.from, 1);
    expect(firstRange.to, 4);
    expect(firstRange.empty, isFalse);

    expect(state.doc.toJsString().toDart, 'one\ntwo');
    expect(state.doc.length, 7);
    expect(state.doc.lines, 2);
    expect(state.doc.line(2).text.toDart, 'two');
    // Multiple selections are disabled by default, so the state retains only
    // the selection identified by mainIndex.
    expect(state.selection.ranges.toDart, hasLength(1));
    expect(state.selection.main.anchor, 7);
    expect(state.selection.main.empty, isTrue);
  });

  test('EditorSelection.single creates a single selection', () {
    final selection = EditorSelection.single(2);

    expect(selection.ranges.toDart, hasLength(1));
    expect(selection.main.anchor, 2);
    expect(selection.main.head, 2);
    expect(selection.main.empty, isTrue);
  });

  test('EditorView dispatch applies ChangeSpec and TransactionSpec', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);
    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(EditorStateConfig(doc: 'hello'.toJS)),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    view.dispatch(
      TransactionSpec(
        changes: ChangeSpec(from: 1, to: 4, insert: 'i'.toJS),
        selection: EditorSelection.create(
          <SelectionRange>[EditorSelection.cursor(2)].toJS,
        ),
      ),
    );

    expect(view.state.doc.toJsString().toDart, 'hio');
    expect(view.state.selection.main.anchor, 2);
    expect(view.contentDOM, isNotNull);
    expect(view.contentDOM.classList.contains('cm-content'), isTrue);
  });

  test('EditorView posAtCoords resolves coordinate position', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);
    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(EditorStateConfig(doc: 'hello world'.toJS)),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    final coords = view.coordsAtPos(2);
    if (coords != null) {
      final pos = view.posAtCoords(EditorCoords(x: coords.left + 2, y: coords.top + 2));
      expect(pos, isNotNull);
    }
  });

  test('diagnostic hover renders Apply fix and reports its range', () async {
    final parent = web.HTMLDivElement()
      ..style.width = '320px'
      ..style.height = '120px';
    web.document.body!.append(parent);
    int? requestedFrom;
    int? requestedTo;
    int? requestedPosition;

    final lintSource = ((EditorView _) {
      return [
        {
          'from': 1,
          'to': 4,
          'severity': 'warning',
          'message': 'Use const',
        },
      ].jsify();
    }).toJS;
    final state = EditorState.create(
      EditorStateConfig(
        doc: 'test'.toJS,
        extensions: [
          linter(lintSource, {'delay': 0}.jsify() as JSObject),
          diagnosticHoverToolbar(
            <ToolbarAction>[
              ToolbarAction(
                label: 'Unavailable fix'.toJS,
                isAvailable: ((EditorView _, int from, int to, JSArray<JSObject> diagnostics) {
                  return Future.value(false.toJS).toJS;
                }).toJS,
                run: ((EditorView _, int from, int to, JSArray<JSObject> diagnostics) {
                  expect(
                    true,
                    isFalse,
                    reason: 'Unavailable toolbar actions must not be rendered.',
                  );
                }).toJS,
              ),
              ToolbarAction(
                label: 'Apply fix'.toJS,
                isAvailable: ((EditorView _, int from, int to, JSArray<JSObject> diagnostics) {
                  return Future.value(true.toJS).toJS;
                }).toJS,
                run: ((EditorView _, int from, int to, JSArray<JSObject> diagnostics, int position) {
                  expect(diagnostics.toDart, hasLength(1));
                  requestedFrom = from;
                  requestedTo = to;
                  requestedPosition = position;
                }).toJS,
              ),
            ].toJS,
          ),
        ].toJS,
      ),
    );
    final view = EditorView(EditorViewConfig(parent: parent, state: state));

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(view.dom.querySelector('.cm-lintRange'), isNotNull);
    final rect = view.coordsAtPos(2)!;
    final content = view.dom.querySelector('.cm-content')!;
    content.dispatchEvent(
      web.MouseEvent(
        'mousemove',
        web.MouseEventInit(
          bubbles: true,
          clientX: ((rect.left + rect.right) / 2).round(),
          clientY: ((rect.top + rect.bottom) / 2).round(),
        ),
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 1000));

    final buttons = web.document.querySelectorAll('.cm-diagnostic-toolbar-btn');
    expect(buttons.length, 1);
    final button = buttons.item(0) as web.HTMLButtonElement?;
    expect(button, isNotNull);
    expect(button!.textContent, 'Apply fix');
    button.click();

    expect(requestedFrom, 1);
    expect(requestedTo, 4);
    expect(requestedPosition, 2);
  });

  test('diagnostic hover tracks a deliberate move within the diagnostic', () async {
    final parent = web.HTMLDivElement()
      ..style.width = '320px'
      ..style.height = '120px';
    web.document.body!.append(parent);
    int? requestedPosition;
    final state = EditorState.create(
      EditorStateConfig(
        doc: 'alpha + beta'.toJS,
        extensions: [
          linter(null),
          diagnosticHoverToolbar(
            [
              ToolbarAction(
                label: 'Show Quick Fix'.toJS,
                run: ((EditorView _, int from, int to, JSArray<JSObject> diagnostics, int position) {
                  requestedPosition = position;
                }).toJS,
              ),
            ].toJS,
          ),
        ].toJS,
      ),
    );
    final view = EditorView(EditorViewConfig(parent: parent, state: state));
    addTearDown(() {
      view.destroy();
      parent.remove();
    });
    view.dispatch(
      setDiagnostics(
        view.state,
        [
          CMDiagnostic({'from': 0, 'to': 12, 'severity': 'warning', 'message': 'Problem'}.jsify() as JSObject),
        ].toJS,
      ),
    );

    void moveTo(int position) {
      final rect = view.coordsAtPos(position)!;
      view.contentDOM.dispatchEvent(
        web.MouseEvent(
          'mousemove',
          web.MouseEventInit(
            bubbles: true,
            clientX: rect.left.round(),
            clientY: ((rect.top + rect.bottom) / 2).round(),
          ),
        ),
      );
    }

    await Future<void>.delayed(const Duration(milliseconds: 100));
    moveTo(2);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final button = web.document.querySelector('.cm-diagnostic-toolbar-btn') as web.HTMLButtonElement;
    moveTo(10);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    // Passing back over another symbol on the way to the button must not
    // replace the position where the pointer deliberately rested.
    moveTo(2);
    button.dispatchEvent(web.MouseEvent('mousemove', web.MouseEventInit(bubbles: true)));
    button.click();
    expect(requestedPosition, 10);

    view.scrollDOM.dispatchEvent(web.Event('scroll'));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(web.document.querySelector('.cm-diagnostic-toolbar-btn'), isNull);

    moveTo(10);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(web.document.querySelector('.cm-diagnostic-toolbar-btn'), isNotNull);
    view.dispatch(TransactionSpec(changes: ChangeSpec(from: 0, insert: 'prefix '.toJS)));
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(web.document.querySelector('.cm-diagnostic-toolbar-btn'), isNull);
  });

  test('all language factories produce CodeMirror extensions', () {
    final extensions = <JSAny>[
      dart(),
      yaml(),
      markdown(),
      javascript(),
      html(),
      css(),
      json(),
      xml(),
      sass(),
      sql(),
    ].toJS;

    final state = EditorState.create(
      EditorStateConfig(doc: 'void main() {}'.toJS, extensions: extensions),
    );

    expect(state.doc.toJsString().toDart, 'void main() {}');
  });

  test('dart language provides the comment tokens used by commands', () {
    final state = EditorState.create(
      EditorStateConfig(
        doc: 'void main() {}'.toJS,
        extensions: <JSAny>[dart()].toJS,
      ),
    );
    final languageDataAt = state.getProperty<JSFunction>(
      'languageDataAt'.toJS,
    );
    final values =
        languageDataAt.callAsFunction(
              state,
              'commentTokens'.toJS,
              0.toJS,
            )!
            as JSArray<JSObject>;
    final commentTokens = values.toDart.single;
    final block = commentTokens.getProperty<JSObject>('block'.toJS);

    expect(commentTokens.getProperty<JSString>('line'.toJS).toDart, '//');
    expect(block.getProperty<JSString>('open'.toJS).toDart, '/*');
    expect(block.getProperty<JSString>('close'.toJS).toDart, '*/');
  });

  test('extraKeymap Alt-m jumps cursor to matching bracket', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);

    // Document: "void main() {}"
    // indices:   01234567890123
    // '(' is at 9, ')' is at 10, '{' is at 12, '}' is at 13
    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(
          EditorStateConfig(
            doc: 'void main() {}'.toJS,
            selection: EditorSelection.single(12), // at '{'
            extensions: <JSAny>[
              keymapOf(extraKeymap),
              basicSetup,
              dart(),
            ].toJS,
          ),
        ),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    expect(view.state.selection.main.head, 12);

    // Dispatch Alt-m
    final content = view.dom.querySelector('.cm-content')!;
    content.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: 'm',
          altKey: true,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );

    // Cursor should have jumped to matching '}' (index 14 / after '}')
    expect(view.state.selection.main.head, 14);
  });

  test('extraKeymap Shift-Alt-Å toggles block comment', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);

    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(
          EditorStateConfig(
            doc: 'print("hello");'.toJS,
            selection: EditorSelection.single(0, 15),
            extensions: <JSAny>[
              keymapOf(extraKeymap),
              basicSetup,
              dart(),
            ].toJS,
          ),
        ),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    final content = view.dom.querySelector('.cm-content')!;
    content.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: 'Å',
          altKey: true,
          shiftKey: true,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );

    expect(view.state.doc.toJsString().toDart, '/* print("hello"); */');
  });

  test('extraKeymap Alt-µ jumps cursor to matching bracket', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);

    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(
          EditorStateConfig(
            doc: 'void main() {}'.toJS,
            selection: EditorSelection.single(12), // at '{'
            extensions: <JSAny>[
              keymapOf(extraKeymap),
              basicSetup,
              dart(),
            ].toJS,
          ),
        ),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    expect(view.state.selection.main.head, 12);

    final content = view.dom.querySelector('.cm-content')!;
    content.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: 'µ',
          altKey: true,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );

    expect(view.state.selection.main.head, 14);
  });

  test('extraKeymap Mod-Shift-l selects all occurrences from cursor inside a word', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);

    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(
          EditorStateConfig(
            doc: 'int count = 0; count++; print(count);'.toJS,
            selection: EditorSelection.single(6), // inside first "count"
            extensions: <JSAny>[
              keymapOf(extraKeymap),
              basicSetup,
              dart(),
            ].toJS,
          ),
        ),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    final isMac = web.window.navigator.platform.toLowerCase().contains('mac');
    final content = view.dom.querySelector('.cm-content')!;
    content.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: 'L',
          metaKey: isMac,
          ctrlKey: !isMac,
          shiftKey: true,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );

    expect(view.state.selection.ranges.length, 3);
    for (int i = 0; i < view.state.selection.ranges.length; i++) {
      final range = view.state.selection.ranges[i];
      final text = view.state.sliceDoc(range.from, range.to).toDart;
      expect(text, 'count');
    }
  });

  test('foldCode and unfoldCode fold and unfold line with bracket shortcuts', () {
    final parent = web.HTMLDivElement();
    web.document.body!.append(parent);

    final view = EditorView(
      EditorViewConfig(
        parent: parent,
        state: EditorState.create(
          EditorStateConfig(
            doc: 'void main() {\n  print("hello");\n}\n'.toJS,
            selection: EditorSelection.single(0), // line 1
            extensions: <JSAny>[
              basicSetup,
              dart(),
            ].toJS,
          ),
        ),
      ),
    );

    addTearDown(() {
      view.destroy();
      parent.remove();
    });

    final isMac = web.window.navigator.platform.toLowerCase().contains('mac');
    final content = view.dom.querySelector('.cm-content')!;

    // Dispatch fold shortcut: Cmd-Alt-[ on macOS, Ctrl-Shift-[ on others.
    // On non-Mac keyboards, Shift+[ produces '{' with keyCode 219.
    content.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: isMac ? '[' : '{',
          code: 'BracketLeft',
          keyCode: 219,
          metaKey: isMac,
          altKey: isMac,
          ctrlKey: !isMac,
          shiftKey: !isMac,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );

    // A fold widget (.cm-foldPlaceholder) should appear in the DOM
    expect(view.dom.querySelector('.cm-foldPlaceholder'), isNotNull);

    // Dispatch unfold shortcut: Cmd-Alt-] on macOS, Ctrl-Shift-] on others.
    // On non-Mac keyboards, Shift+] produces '}' with keyCode 221.
    content.dispatchEvent(
      web.KeyboardEvent(
        'keydown',
        web.KeyboardEventInit(
          key: isMac ? ']' : '}',
          code: 'BracketRight',
          keyCode: 221,
          metaKey: isMac,
          altKey: isMac,
          ctrlKey: !isMac,
          shiftKey: !isMac,
          bubbles: true,
          cancelable: true,
        ),
      ),
    );

    expect(view.dom.querySelector('.cm-foldPlaceholder'), isNull);
  });
}
