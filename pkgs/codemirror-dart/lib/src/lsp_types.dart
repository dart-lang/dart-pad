// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:convert';
import 'dart:js_interop';

import 'types.dart';

@JS('JSON.stringify')
external JSString? _jsonStringify(JSAny? value);

Map<String, Object?> _decodeJsonObject(JSObject object) {
  final encoded = _jsonStringify(object)?.toDart;
  if (encoded == null) {
    throw const FormatException('Failed to serialize LSP JS object to JSON.');
  }
  final decoded = jsonDecode(encoded);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('Expected LSP JS value to serialize to a JSON object.');
  }
  return decoded;
}

/// Client interface for communicating with an LSP server.
extension type LSPClient._(JSObject _) implements JSObject {
  external void sync();
  external JSPromise request(JSString method, JSObject params);
}

/// Represents a 0-based line/character position in an LSP document.
extension type LSPPosition(JSObject _) implements JSObject {
  external int get line;
  external int get character;
}

/// Represents an LSP `WorkspaceEdit` returned from the language server.
extension type LSPWorkspaceEdit(JSObject _) implements JSObject {
  /// Converts this workspace edit to a Dart map via JSON serialization so
  /// integer fields (e.g. `line`, `character`, `version`) remain `int` under
  /// both `dart2js` and `dart2wasm` while preserving all LSP fields losslessly.
  Map<String, Object?> toDartMap() => _decodeJsonObject(this);
}

/// Represents an LSP `Command` attached to a code action.
extension type LSPCommand(JSObject _) implements JSObject {
  external JSString? get title;
  external JSString get command;
  external JSArray<JSAny?>? get arguments;

  /// Converts [arguments] from JavaScript JSON values to Dart objects with
  /// consistent `int`/`double` semantics across `dart2js` and `dart2wasm`.
  List<Object?>? argumentsToDart() {
    final jsArguments = arguments;
    if (jsArguments == null) {
      return null;
    }
    final encoded = _jsonStringify(jsArguments)?.toDart;
    if (encoded == null) {
      return null;
    }
    return jsonDecode(encoded) as List<Object?>;
  }
}

/// Represents an LSP code action returned from the language server.
extension type LSPCodeAction(JSObject _) implements JSObject {
  external JSString get title;
  external JSString? get kind;
  external LSPWorkspaceEdit? get edit;
  external LSPCommand? get command;
}

/// Plugin providing LSP integration for an [EditorView].
@JS('window._codemirror.LSPPlugin')
extension type LSPPlugin._(JSObject _) implements JSObject {
  external static LSPPlugin? get(EditorView view);

  external LSPClient get client;
  external JSString get uri;
  external LSPPosition toPosition(int pos);
  external int fromPosition(JSObject pos);
}
