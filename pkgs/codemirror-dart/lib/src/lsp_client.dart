// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:js_interop';
import 'package:web/web.dart' as web;

import 'lsp_types.dart';

extension type _LSPProgressParams(JSObject _) implements JSObject {
  external JSAny? get token;
  external JSAny? get value;
}

extension type _LSPProgressValue(JSObject _) implements JSObject {
  external JSAny? get kind;
}

String? _analyzingProgressKind(JSAny? params) {
  if (!params.isA<JSObject>()) {
    return null;
  }
  final progress = _LSPProgressParams(params as JSObject);
  final token = progress.token;
  if (!token.isA<JSString>() || (token as JSString).toDart != 'ANALYZING') {
    return null;
  }
  final value = progress.value;
  if (!value.isA<JSObject>()) {
    return null;
  }
  final kind = _LSPProgressValue(value as JSObject).kind;
  return kind.isA<JSString>() ? (kind as JSString).toDart : null;
}

extension type _LspClientHandle(JSObject _) implements JSObject {
  external JSObject createExtension(JSString uri);
  external void receiveFromServer(JSString msg);
  external void dispose();
}

@JS('window._codemirror.createLspClient')
external _LspClientHandle _createLspClient(
  JSFunction sendToServer,
  JSString rootUri,
  JSFunction onDisplayFile,
  JSFunction onWorkspaceEdit,
  JSArray<NotificationHandler> notificationHandlers,
  JSAny language,
);

extension _LSPClientProperties on JSObject {
  external set isAnalyzing(bool value);

  external JSPromise? get analysisFinished;
  external set analysisFinished(JSPromise? value);
}

@anonymous
extension type NotificationHandler._(JSObject _) implements JSObject {
  external factory NotificationHandler({JSString method, JSFunction callback});
}

/// A bidirectional JS-interop tunnel bounding the CodeMirror LSP Client logic
/// to a backend Dart LanguageServer RPC connection.
///
/// One [CodeMirrorLspClient] represents the shared language-server connection
/// for a workspace. Call [createExtension] for every editor/file that should
/// participate in that shared connection.
class CodeMirrorLspClient {
  final _LspClientHandle _handle;
  final StreamController<bool> _analysisStatusController = StreamController<bool>.broadcast();
  bool _disposed = false;

  CodeMirrorLspClient._(this._handle);

  /// Stream of analysis status changes (isAnalyzing).
  Stream<bool> get analysisStatus => _analysisStatusController.stream;

  /// Creates a new LSP client that connects to the language server and
  /// performs the initialize handshake.
  ///
  /// The [sendToServer] callback fires whenever any editor sends an LSP
  /// request or notification.
  ///
  /// The [rootUri] anchors the virtual workspace directory used during the
  /// initialize handshake.
  ///
  /// The [onWorkspaceEdit] callback applies workspace-wide edits returned by
  /// editor-initiated LSP operations such as symbol rename. Its future is
  /// awaited before the operation completes, and failures are propagated back
  /// to CodeMirror so they can be reported to the user.
  factory CodeMirrorLspClient(
    void Function(String) sendToServer,
    String rootUri, {
    required Future<void> Function(String) onDisplayFile,
    required Future<void> Function(Map<String, Object?>) onWorkspaceEdit,
    // Expects a JS LanguageSupport object (from dartLanguage()), not the
    // bundled array returned by dart().
    required JSObject language,
  }) {
    late final CodeMirrorLspClient instance;

    Completer<void>? analysisFinishedCompleter;
    Timer? analysisTimeout;

    final notificationHandlers = [
      NotificationHandler(
        method: r'$/progress'.toJS,
        callback: ((JSObject client, JSAny? params) {
          if (instance._disposed) {
            return true.toJS;
          }
          final kind = _analyzingProgressKind(params);
          if (kind != null) {
            final bool isAnalyzing;
            switch (kind) {
              case 'begin':
                isAnalyzing = true;
              case 'end':
                isAnalyzing = false;
              default:
                return false.toJS;
            }

            client.isAnalyzing = isAnalyzing;
            instance._analysisStatusController.add(isAnalyzing);

            if (isAnalyzing) {
              if (client.analysisFinished == null) {
                final completer = Completer<void>();
                analysisFinishedCompleter = completer;
                client.analysisFinished = completer.future.toJS;

                analysisTimeout?.cancel();
                analysisTimeout = Timer(const Duration(seconds: 30), () {
                  if (!completer.isCompleted) {
                    web.console.warn('Analyzer status timeout reached. Resolving deferred requests.'.toJS);
                    completer.complete();
                  }
                  if (identical(analysisFinishedCompleter, completer)) {
                    analysisFinishedCompleter = null;
                    client.analysisFinished = null;
                  }
                  analysisTimeout = null;
                });
              }
            } else {
              final timeout = analysisTimeout;
              if (timeout != null) {
                timeout.cancel();
                analysisTimeout = null;
              }

              final completer = analysisFinishedCompleter;
              if (completer != null && !completer.isCompleted) {
                completer.complete();
              }
              analysisFinishedCompleter = null;
              client.analysisFinished = null;
            }
            return true.toJS;
          }
          return false.toJS;
        }).toJS,
      ),
    ].toJS;

    final handle = _createLspClient(
      ((JSString msg) {
        sendToServer(msg.toDart);
      }).toJS,
      rootUri.toJS,
      ((JSString uri) {
        return onDisplayFile(uri.toDart).toJS;
      }).toJS,
      ((LSPWorkspaceEdit edit) {
        return onWorkspaceEdit(edit.toDartMap()).toJS;
      }).toJS,
      notificationHandlers,
      language,
    );

    instance = CodeMirrorLspClient._(handle);
    return instance;
  }

  /// Creates a file-specific CodeMirror extension to mount into an editor.
  JSObject createExtension(String uri) => _handle.createExtension(uri.toJS);

  /// Pipes inbound JSON-RPC responses retrieved from the backend language
  /// server straight into the frontend CodeMirror evaluator.
  void receiveFromServer(String msg) {
    if (_disposed) {
      return;
    }
    _handle.receiveFromServer(msg.toJS);
  }

  /// Disconnects the JS client and clears its pending request timers.
  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _handle.dispose();
    await _analysisStatusController.close();
  }
}
