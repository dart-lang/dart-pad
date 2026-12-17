// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:js_interop';

import 'package:codemirror_dart/codemirror_dart.dart' as cm;
import 'package:web/web.dart' as web;

import '../lsp/language_server_client.dart';

/// Represents the scroll and selection state of a [CodeMirrorEditor].
class EditorViewState {
  final double scrollTop;
  final double scrollLeft;
  final cm.EditorSelection selection;

  const EditorViewState({
    required this.scrollTop,
    required this.scrollLeft,
    required this.selection,
  });
}

/// A wrapper around CodeMirror 6's [cm.EditorView] that integrates with the
/// language server features (such as syntax highlighting, diagnostics,
/// code actions, renaming, and hover tooltips).
final class CodeMirrorEditor {
  CodeMirrorEditor._(this.view, this.langCompartment, this.filePath, this._languageServerClient);

  /// Creates a new [CodeMirrorEditor] inside the given [element].
  ///
  /// The editor is configured with Dart syntax highlighting and LSP integration
  /// if the specified [filePath] is a Dart file.
  ///
  /// Optional callbacks can be provided:
  /// - [onUpdate] is triggered when the document text changes.
  /// - [onSave] is triggered on Cmd/Ctrl+S keypress.
  /// - [onRun] is triggered on Cmd/Ctrl+Enter keypress.
  /// - [onBlur] is triggered when the editor loses focus.
  /// - [onCodeActionRequested] is triggered on Cmd/Ctrl+. keypress.
  /// - [onQuickFixRequested] is triggered from a diagnostic hover action.
  /// - [onQuickFixAvailabilityRequested] controls whether that action is shown.
  /// - [readOnly] prevents both user-initiated and programmatic document changes.
  factory CodeMirrorEditor(
    web.HTMLElement element, {
    required String filePath,
    String? initialDoc,
    void Function(String text)? onUpdate,
    void Function()? onSave,
    void Function()? onRun,
    void Function()? onBlur,
    void Function()? onCodeActionRequested,
    void Function(int from, int to, int hoverPosition)? onQuickFixRequested,
    Future<bool> Function(int from, int to)? onQuickFixAvailabilityRequested,
    LanguageServerClient? languageServerClient,
    bool readOnly = false,
  }) {
    final langCompartment = cm.Compartment();

    final state = cm.EditorState.create(
      cm.EditorStateConfig(
        doc: (initialDoc ?? '').toJS,
        extensions: [
          // Intercept Mod-Shift-M (diagnostics panel shortcut) to prevent default panel from opening.
          cm.keymapOf(
            [
              cm.KeyBinding(key: 'Mod-Shift-m'.toJS, run: ((cm.EditorView view) => true.toJS).toJS),
              cm.KeyBinding(key: 'Mod-Shift-M'.toJS, run: ((cm.EditorView view) => true.toJS).toJS),
            ].toJS,
          ),
          if (onSave != null)
            cm.keymapOf(
              [
                cm.KeyBinding(
                  key: 'Mod-s'.toJS,
                  run: ((cm.EditorView view) {
                    onSave();
                    return true.toJS;
                  }).toJS,
                ),
              ].toJS,
            ),
          if (onRun != null)
            cm.keymapOf(
              [
                cm.KeyBinding(
                  key: 'Mod-Enter'.toJS,
                  run: ((cm.EditorView view) {
                    onRun();
                    return true.toJS;
                  }).toJS,
                ),
              ].toJS,
            ),
          cm.keymapOf(cm.extraKeymap),
          cm.basicSetup,
          cm.indentUnitOf('  '.toJS),
          cm.gotoDefinitionOnClick(),
          cm.keymapOf([cm.indentWithTab as cm.KeyBinding].toJS),
          cm.dartpadTheme,
          cm.lintGutter(),
          cm.linter(null),
          cm.EditorView.updateListener.of(
            ((cm.ViewUpdate update) {
              if (update.docChanged && onUpdate != null) {
                onUpdate(update.state.doc.toJsString().toDart);
              }
              if (update.focusChanged && !update.view.hasFocus && onBlur != null) {
                onBlur();
              }
            }).toJS,
          ),
          if (readOnly) cm.EditorState.readOnly.of(true.toJS),
          if (readOnly)
            cm.EditorState.changeFilter.of(
              ((JSObject _) => false.toJS).toJS,
            ),
          langCompartment.of(_languageExtension(filePath, languageServerClient)),
          if (onCodeActionRequested != null)
            cm.keymapOf(
              [
                cm.KeyBinding(
                  key: 'Mod-.'.toJS,
                  run: ((cm.EditorView view) {
                    onCodeActionRequested();
                    return true.toJS;
                  }).toJS,
                ),
              ].toJS,
            ),
          if (onQuickFixRequested != null)
            cm.diagnosticHoverToolbar(
              [
                cm.ToolbarAction(
                  label: 'Show Quick Fix'.toJS,
                  isAvailable: onQuickFixAvailabilityRequested == null
                      ? null
                      : ((cm.EditorView view, int from, int to, JSArray<JSObject> _) {
                          return onQuickFixAvailabilityRequested(from, to).then((available) => available.toJS).toJS;
                        }).toJS,
                  run: ((cm.EditorView view, int from, int to, JSArray<JSObject> _, int hoverPosition) {
                    onQuickFixRequested(from, to, hoverPosition);
                  }).toJS,
                ),
              ].toJS,
            ),
        ].toJS,
      ),
    );

    final view = cm.EditorView(
      cm.EditorViewConfig(
        state: state,
        parent: element,
      ),
    );

    final editor = CodeMirrorEditor._(view, langCompartment, filePath, languageServerClient);
    return editor;
  }

  /// The active file path.
  String filePath;

  /// The underlying CodeMirror [cm.EditorView] instance.
  final cm.EditorView view;

  LanguageServerClient? _languageServerClient;
  LanguageServerClient? get languageServerClient => _languageServerClient;

  final cm.Compartment langCompartment;

  /// Gets the current text content of the editor.
  String get text => view.state.doc.toJsString().toDart;

  /// Sets the text content of the editor, replacing the entire document.
  set text(String value) {
    view.dispatch(
      cm.TransactionSpec(
        changes: cm.ChangeSpec(
          from: 0,
          to: view.state.doc.length,
          insert: value.toJS,
        ),
      ),
    );
  }

  /// Applies a list of LSP document edits to the editor.
  void applyEdits(List<Object?> edits) {
    if (edits.isEmpty) {
      return;
    }

    final doc = view.state.doc;
    final changeSpecs = edits.map((e) {
      final editMap = Map<String, Object?>.from(e as Map);
      final range = editMap['range'] as Map;
      final start = range['start'] as Map;
      final end = range['end'] as Map;

      final startLine = (start['line'] as num).toInt();
      final startChar = (start['character'] as num).toInt();
      final endLine = (end['line'] as num).toInt();
      final endChar = (end['character'] as num).toInt();

      final startOffset = doc.line(startLine + 1).from + startChar;
      final endOffset = doc.line(endLine + 1).from + endChar;
      final newText = editMap['newText'] as String;

      return cm.ChangeSpec(
        from: startOffset,
        to: endOffset,
        insert: newText.toJS,
      );
    }).toList();

    changeSpecs.sort((specA, specB) => specA.from.compareTo(specB.from));

    view.dispatch(
      cm.TransactionSpec(
        changes: changeSpecs.toJS,
      ),
    );
  }

  /// Formats the document through the LSP client.
  ///
  /// Returns after formatting edits have been applied, or `false` when no
  /// formatting request could be completed.
  Future<bool> format() async {
    if (!_isDartFile(filePath)) {
      return false;
    }

    return (await cm.formatDocumentAsync(view).toDart).toDart;
  }

  /// Opens symbol rename at [position], preserving the current selection.
  ///
  /// If [expectedDocument] has changed, no rename request is sent.
  Future<bool> renameSymbol({int? position, cm.Text? expectedDocument}) async {
    if (!_isDartFile(filePath)) {
      return false;
    }
    return (await cm.startRenameAt(view, position, expectedDocument).toDart).toDart;
  }

  /// Focuses the editor input.
  void focus() {
    view.focus();
  }

  /// Destroys the editor view.
  void destroy() {
    view.destroy();
  }

  /// Reconfigures language-specific extensions when a file is renamed or swapped.
  void applyRename(String newFilePath) {
    if (newFilePath == filePath) {
      return;
    }
    // Clear stale editor diagnostics when the file path changes (squiggly lines).
    view.dispatch(cm.setDiagnostics(view.state, <cm.CMDiagnostic>[].toJS));
    filePath = newFilePath;
    view.dispatch(
      cm.TransactionSpec(
        effects: langCompartment.reconfigure(
          _languageExtension(newFilePath, _languageServerClient),
        ),
      ),
    );
  }

  /// Reconfigures LSP support. Passing null leaves a normal syntax-highlighted editor.
  void attachLanguageServerClient(LanguageServerClient? languageServerClient) {
    if (identical(_languageServerClient, languageServerClient)) {
      return;
    }
    _languageServerClient = languageServerClient;
    view.dispatch(
      cm.TransactionSpec(
        effects: langCompartment.reconfigure(
          _languageExtension(filePath, _languageServerClient),
        ),
      ),
    );
  }

  /// Triggers a refresh of the LSP semantic tokens/highlighting.
  void triggerLspRefresh() {
    view.dispatch(
      cm.TransactionSpec(
        effects: cm.forceSemanticTokensRefresh.of(null),
      ),
    );
  }

  /// Saves the current scroll and selection state of the editor.
  EditorViewState saveViewState() {
    return EditorViewState(
      scrollTop: view.scrollDOM.scrollTop,
      scrollLeft: view.scrollDOM.scrollLeft,
      selection: view.state.selection,
    );
  }

  /// Restores a previously saved [EditorViewState] (scroll and selection).
  void restoreViewState(EditorViewState state) {
    view.dispatch(
      cm.TransactionSpec(
        selection: state.selection,
      ),
    );
    web.window.requestAnimationFrame(
      ((double time) {
        view.scrollDOM.scrollTop = state.scrollTop;
        view.scrollDOM.scrollLeft = state.scrollLeft;
      }).toJS,
    );
  }

  /// Requests a layout measurement from CodeMirror.
  void requestMeasure() {
    view.requestMeasure();
  }

  /// Moves the cursor to the specified [line] and [character] position, and scrolls it into view.
  ///
  /// The [line] and [character] parameters are 0-indexed.
  void goToPosition(int line, int character) {
    final doc = view.state.doc;
    final safeLine = (line + 1).clamp(1, doc.lines);
    final lineInfo = doc.line(safeLine);
    final safeCharacter = character.clamp(0, lineInfo.length);
    final pos = lineInfo.from + safeCharacter;

    view.dispatch(
      cm.TransactionSpec(
        selection: cm.EditorSelection.single(pos),
        effects: cm.EditorView.scrollIntoView(
          pos,
          cm.ScrollIntoViewOptions(y: 'center'.toJS),
        ),
      ),
    );
    view.focus();
  }

  /// Hides all active tooltips in the CodeMirror editor.
  static void hideAllTooltips() {
    final tooltips = web.document.querySelectorAll('.cm-tooltip');
    for (int i = 0; i < tooltips.length; i++) {
      final el = tooltips.item(i) as web.HTMLElement?;
      if (el != null) {
        el.style.visibility = 'hidden';
        el.style.opacity = '0';
        el.style.pointerEvents = 'none';
      }
    }
  }
}

bool _isDartFile(String filePath) => filePath.endsWith('.dart');

/// Returns the CodeMirror language extension for Dart or non-Dart files, or null.
JSAny _languageExtension(String filePath, LanguageServerClient? languageServerClient) {
  final extension = filePath.split('.').last.toLowerCase();
  return switch (extension) {
    'dart' => [
      cm.dart(),
      if (languageServerClient case final lsc?) lsc.createCodeMirrorExtension(filePath),
    ].toJS,
    'yaml' || 'yml' || 'lock' => cm.yaml(),
    'md' || 'markdown' => cm.markdown(),
    'js' || 'ts' => cm.javascript(),
    'html' => cm.html(),
    'css' => cm.css(),
    'json' => cm.json(),
    'xml' => cm.xml(),
    'scss' || 'sass' => cm.sass(),
    'sql' => cm.sql(),
    _ => JSArray(),
  };
}
