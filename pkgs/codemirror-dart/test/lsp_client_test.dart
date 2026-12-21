// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:codemirror_dart/codemirror_dart.dart';
import 'package:fake_async/fake_async.dart';
import 'package:test/test.dart';

import 'browser_test_utils.dart';

void main() {
  late JSFunction originalCreateLspClient;
  late JSFunction sendToServerCallback;
  late JSFunction displayFileCallback;
  late JSFunction workspaceEditCallback;
  late JSFunction progressCallback;
  late JSObject fakeHandle;
  late JSObject language;
  late String capturedRootUri;
  late String createdExtensionUri;
  late String receivedMessage;
  late int disposeCalls;

  setUpAll(verifyCodeMirrorBundleLoaded);

  setUp(() {
    disposeCalls = 0;
    originalCreateLspClient = codeMirrorNamespace.getProperty<JSFunction>(
      'createLspClient'.toJS,
    );
    fakeHandle = JSObject()
      ..setProperty(
        'createExtension'.toJS,
        ((JSString uri) {
          createdExtensionUri = uri.toDart;
          return {'uri': uri}.jsify() as JSObject;
        }).toJS,
      )
      ..setProperty(
        'receiveFromServer'.toJS,
        ((JSString message) {
          receivedMessage = message.toDart;
        }).toJS,
      )
      ..setProperty(
        'dispose'.toJS,
        (() {
          disposeCalls++;
        }).toJS,
      );
    language = JSObject();

    codeMirrorNamespace.setProperty(
      'createLspClient'.toJS,
      ((
            JSFunction sendToServer,
            JSString rootUri,
            JSFunction onDisplayFile,
            JSFunction onWorkspaceEdit,
            JSArray notificationHandlers,
            JSAny capturedLanguage,
          ) {
            sendToServerCallback = sendToServer;
            displayFileCallback = onDisplayFile;
            workspaceEditCallback = onWorkspaceEdit;
            capturedRootUri = rootUri.toDart;
            expect(capturedLanguage, equals(language));

            final handler = notificationHandlers.toDart.single as JSObject;
            expect(
              handler.getProperty<JSString>('method'.toJS).toDart,
              r'$/progress',
            );
            progressCallback = handler.getProperty<JSFunction>(
              'callback'.toJS,
            );
            return fakeHandle;
          })
          .toJS,
    );
  });

  tearDown(() {
    codeMirrorNamespace.setProperty(
      'createLspClient'.toJS,
      originalCreateLspClient,
    );
  });

  test('bridges callbacks and delegates messages and extensions', () async {
    final outgoingMessages = <String>[];
    final displayedUris = <String>[];
    final appliedWorkspaceEdits = <Map<String, Object?>>[];
    final displayCompleter = Completer<void>();
    final workspaceEditCompleter = Completer<void>();
    final client = CodeMirrorLspClient(
      outgoingMessages.add,
      'file:///workspace',
      onDisplayFile: (uri) {
        displayedUris.add(uri);
        return displayCompleter.future;
      },
      onWorkspaceEdit: (edit) {
        appliedWorkspaceEdits.add(edit);
        return workspaceEditCompleter.future;
      },
      language: language,
    );

    expect(capturedRootUri, 'file:///workspace');

    sendToServerCallback.callAsFunction(null, 'outbound'.toJS);
    expect(outgoingMessages, ['outbound']);

    final displayPromise =
        displayFileCallback.callAsFunction(
              null,
              'file:///other.dart'.toJS,
            )!
            as JSPromise;
    expect(displayedUris, ['file:///other.dart']);
    var displayCompleted = false;
    final displayFuture = displayPromise.toDart;
    unawaited(displayFuture.then((_) => displayCompleted = true));
    await pumpEventQueue();
    expect(displayCompleted, isFalse);
    displayCompleter.complete();
    await displayFuture;
    expect(displayCompleted, isTrue);

    final workspaceEditPromise =
        workspaceEditCallback.callAsFunction(
              null,
              {
                    'documentChanges': [
                      {
                        'textDocument': {
                          'uri': 'file:///main.dart',
                          'version': 1,
                        },
                        'edits': [
                          {
                            'range': {
                              'start': {'line': 0, 'character': 0},
                              'end': {'line': 0, 'character': 4},
                            },
                            'newText': 'entrypoint',
                          },
                        ],
                      },
                    ],
                  }.jsify()
                  as JSObject,
            )!
            as JSPromise;
    expect(appliedWorkspaceEdits, hasLength(1));
    final documentChanges = appliedWorkspaceEdits.single['documentChanges']! as List<Object?>;
    final firstChange = documentChanges.single! as Map<String, Object?>;
    final textDocument = firstChange['textDocument']! as Map<String, Object?>;
    final firstEdit = (firstChange['edits']! as List<Object?>).single! as Map<String, Object?>;
    final range = firstEdit['range']! as Map<String, Object?>;
    final start = range['start']! as Map<String, Object?>;
    final end = range['end']! as Map<String, Object?>;
    expect(textDocument['uri'], 'file:///main.dart');
    expect(textDocument['version'], allOf(isA<int>(), equals(1)));
    expect(start['line'], allOf(isA<int>(), equals(0)));
    expect(start['character'], allOf(isA<int>(), equals(0)));
    expect(end['line'], allOf(isA<int>(), equals(0)));
    expect(end['character'], allOf(isA<int>(), equals(4)));
    expect(firstEdit['newText'], 'entrypoint');
    var workspaceEditCompleted = false;
    final workspaceEditFuture = workspaceEditPromise.toDart;
    unawaited(workspaceEditFuture.then((_) => workspaceEditCompleted = true));
    await pumpEventQueue();
    expect(workspaceEditCompleted, isFalse);
    workspaceEditCompleter.complete();
    await workspaceEditFuture;
    expect(workspaceEditCompleted, isTrue);

    final extension = client.createExtension('file:///main.dart');
    expect(createdExtensionUri, 'file:///main.dart');
    expect(
      extension.getProperty<JSString>('uri'.toJS).toDart,
      'file:///main.dart',
    );

    client.receiveFromServer('inbound');
    expect(receivedMessage, 'inbound');

    await client.dispose();
    await client.dispose();
    client.receiveFromServer('ignored');
    expect(disposeCalls, 1);
    expect(receivedMessage, 'inbound');
  });

  test('reports analyzer status and resolves deferred analysis', () async {
    final client = CodeMirrorLspClient(
      (_) {},
      'file:///workspace',
      onDisplayFile: (_) async {},
      onWorkspaceEdit: (_) async {},
      language: language,
    );
    final statuses = <bool>[];
    final subscription = client.analysisStatus.listen(statuses.add);
    addTearDown(subscription.cancel);
    final jsClient = JSObject();

    progressCallback.callAsFunction(
      null,
      jsClient,
      {
            'token': 'ANALYZING',
            'value': {'kind': 'begin', 'title': 'Analyzing…'},
          }.jsify()
          as JSObject,
    );
    await pumpEventQueue();

    expect(statuses, [isTrue]);
    expect(jsClient.getProperty<JSBoolean>('isAnalyzing'.toJS).toDart, isTrue);
    final analysisFinished = jsClient.getProperty<JSPromise>(
      'analysisFinished'.toJS,
    );
    var analysisCompleted = false;
    final analysisFuture = analysisFinished.toDart;
    unawaited(analysisFuture.then((_) => analysisCompleted = true));
    await pumpEventQueue();
    expect(analysisCompleted, isFalse);

    // Other work and progress reports must not finish the ongoing analysis.
    for (final params in [
      {
        'token': 'OTHER',
        'value': {'kind': 'end'},
      },
      {
        'token': 1,
        'value': {'kind': 'begin', 'title': 'Other work'},
      },
      {
        'token': 'ANALYZING',
        'value': {'kind': 'report'},
      },
      {'token': 'ANALYZING', 'value': 'invalid'},
      <String, Object?>{},
      null,
    ]) {
      final handled = progressCallback.callAsFunction(null, jsClient, params.jsify())! as JSBoolean;
      expect(handled.toDart, isFalse);
      expect(jsClient.getProperty<JSPromise>('analysisFinished'.toJS), equals(analysisFinished));
    }
    await pumpEventQueue();
    expect(statuses, [isTrue]);
    expect(analysisCompleted, isFalse);

    progressCallback.callAsFunction(
      null,
      jsClient,
      {
            'token': 'ANALYZING',
            'value': {'kind': 'begin', 'title': 'Analyzing…'},
          }.jsify()
          as JSObject,
    );
    expect(
      jsClient.getProperty<JSPromise>('analysisFinished'.toJS),
      equals(analysisFinished),
    );

    progressCallback.callAsFunction(
      null,
      jsClient,
      {
            'token': 'ANALYZING',
            'value': {'kind': 'end'},
          }.jsify()
          as JSObject,
    );
    await analysisFuture;
    await pumpEventQueue();

    expect(statuses, [isTrue, isTrue, isFalse]);
    expect(jsClient.getProperty<JSAny?>('analysisFinished'.toJS), isNull);
  });

  test('releases deferred analysis when the server stops reporting', () async {
    CodeMirrorLspClient(
      (_) {},
      'file:///workspace',
      onDisplayFile: (_) async {},
      onWorkspaceEdit: (_) async {},
      language: language,
    );
    final jsClient = JSObject();
    late JSPromise analysisFinished;

    fakeAsync((async) {
      progressCallback.callAsFunction(
        null,
        jsClient,
        {
              'token': 'ANALYZING',
              'value': {'kind': 'begin', 'title': 'Analyzing…'},
            }.jsify()
            as JSObject,
      );
      analysisFinished = jsClient.getProperty<JSPromise>(
        'analysisFinished'.toJS,
      );

      async.elapse(const Duration(seconds: 30));

      expect(jsClient.getProperty<JSAny?>('analysisFinished'.toJS), isNull);
    });

    await expectLater(analysisFinished.toDart, completes);
  });

  test('LSPWorkspaceEdit.toDartMap rejects non-object JSON payloads', () {
    final arrayAsEdit = LSPWorkspaceEdit(JSArray<JSAny?>());
    expect(arrayAsEdit.toDartMap, throwsFormatException);
  });

  test('LSPCommand.argumentsToDart preserves int JSON values and handles null arguments', () {
    final withArgs = LSPCommand(
      {
            'command': 'dart.refactor',
            'arguments': [
              'arg0',
              {'offset': 42, 'ratio': 1.5},
            ],
          }.jsify()
          as JSObject,
    );
    final args = withArgs.argumentsToDart()!;
    expect(args[0], 'arg0');
    final options = args[1]! as Map<String, Object?>;
    expect(options['offset'], allOf(isA<int>(), equals(42)));
    expect(options['ratio'], 1.5);

    final withoutArgs = LSPCommand({'command': 'dart.noop'}.jsify() as JSObject);
    expect(withoutArgs.argumentsToDart(), isNull);
  });
}
