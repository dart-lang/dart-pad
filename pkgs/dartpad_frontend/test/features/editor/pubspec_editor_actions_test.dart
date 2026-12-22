// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/features/editor/components/pubspec_editor_actions.dart';
import 'package:dartpad_frontend/features/shared/app_event_bus.dart';
import 'package:dartpad_frontend/features/shared/components/command_palette_actions.dart';
import 'package:dartpad_frontend/features/shared/events/log_event.dart';
import 'package:dartpad_frontend/features/shared/events/open_console_event.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

void main() {
  late AppEventBus events;

  setUp(() {
    events = AppEventBus();
  });

  tearDown(() async {
    await events.dispose();
  });

  CommandPaletteAction createPubGetAction({
    Future<void> Function()? saveAllFiles,
    required Future<void> Function(String path, String projectRoot) onPubGet,
  }) => CommandPaletteAction(
    label: pubGetAction.label,
    description: pubGetAction.description,
    aliases: pubGetAction.aliases,
    icon: pubGetAction.icon,
    shortcut: pubGetAction.shortcut,
    isEnabled: pubGetAction.isEnabled,
    onExecute: (context) => executePubGetCommand(
      context: context,
      events: events,
      saveAllTabs: saveAllFiles ?? () async {},
      onPubGet: onPubGet,
    ),
  );

  PubspecEditorActions createPubspec({
    required String activeFile,
    Future<void> Function()? saveAllFiles,
    required Future<void> Function(String path, String projectRoot) onPubGet,
    String projectRoot = '',
  }) {
    return PubspecEditorActions(
      activeFile: activeFile,
      context: CommandContext(
        projectDir: parentWorkspacePath(activeFile),
        projectRoot: projectRoot,
      ),
      action: createPubGetAction(saveAllFiles: saveAllFiles, onPubGet: onPubGet),
    );
  }

  testClient('runs root pubspec action in the workspace root', (tester) async {
    String? pubGetPath;
    String? pubGetRoot;
    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        onPubGet: (path, projectRoot) async {
          pubGetPath = path;
          pubGetRoot = projectRoot;
        },
      ),
    );

    expect(
      web.document.querySelector('[aria-label="Pub get"]')!.getAttribute('title'),
      contains('Run pub get in project root'),
    );
    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(pubGetPath, '');
    expect(pubGetRoot, '');
  });

  testClient('uses the directory of a nested pubspec lock and keeps the project root', (tester) async {
    String? pubGetPath;
    String? pubGetRoot;
    tester.pumpComponent(
      createPubspec(
        activeFile: 'packages/example/pubspec.lock',
        projectRoot: 'workspace',
        onPubGet: (path, projectRoot) async {
          pubGetPath = path;
          pubGetRoot = projectRoot;
        },
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(pubGetPath, 'packages/example');
    expect(pubGetRoot, 'workspace');
  });

  testClient('does not render actions for other active files', (tester) {
    tester.pumpComponent(
      createPubspec(
        activeFile: 'packages/example/analysis_options.yaml',
        onPubGet: (_, _) async {},
      ),
    );

    expect(web.document.querySelector('.pubspec-editor-actions'), isNull);
  });

  testClient('renders actions after switching from another active file', (tester) async {
    tester.pumpComponent(createPubspec(activeFile: 'main.dart', onPubGet: (_, _) async {}));
    await pumpEventQueue();
    expect(web.document.querySelector('.pubspec-editor-actions'), isNull);

    tester.binding.detachRootComponent();
    tester.pumpComponent(createPubspec(activeFile: 'pubspec.yaml', onPubGet: (_, _) async {}));
    await pumpEventQueue();

    expect(web.document.querySelector('[aria-label="Pub get"]'), isNotNull);
  });

  testClient('saves all files before running Pub Get', (tester) async {
    final operations = <String>[];
    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        saveAllFiles: () async => operations.add('save-all'),
        onPubGet: (path, _) async => operations.add('pub-get:$path'),
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(operations, ['save-all', 'pub-get:']);
  });

  testClient('opens the console when Pub Get starts', (tester) async {
    final opened = <OpenConsoleEvent>[];
    final consoleSubscription = events.on<OpenConsoleEvent>().listen(opened.add);
    addTearDown(consoleSubscription.cancel);

    final completer = Completer<void>();
    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        onPubGet: (_, _) => completer.future,
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(opened, hasLength(1));

    completer.complete();
    await pumpEventQueue();
  });

  testClient('opens the console even when saving fails', (tester) async {
    final opened = <OpenConsoleEvent>[];
    final consoleSubscription = events.on<OpenConsoleEvent>().listen(opened.add);
    addTearDown(consoleSubscription.cancel);

    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        saveAllFiles: () async => throw StateError('save failed'),
        onPubGet: (_, _) async {},
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(opened, hasLength(1));
  });

  testClient('logs failures, reveals them in the console, and resets busy state', (tester) async {
    final logs = <LogEvent>[];
    final logSubscription = events.on<LogEvent>().listen(logs.add);
    addTearDown(logSubscription.cancel);
    final opened = <OpenConsoleEvent>[];
    final consoleSubscription = events.on<OpenConsoleEvent>().listen(opened.add);
    addTearDown(consoleSubscription.cancel);

    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        onPubGet: (_, _) async => throw StateError('pub failed'),
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(logs.single.level, Level.SEVERE);
    expect(logs.single.message, 'Pub get failed.');
    expect(logs.single.error, isA<StateError>());
    expect(opened.map((event) => event.reveal), [null, same(logs.single)]);

    final pubGet = web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement;
    expect(pubGet.disabled, isFalse);
  });

  testClient('stops after save failure without reporting a Pub failure', (tester) async {
    final logs = <LogEvent>[];
    final logSubscription = events.on<LogEvent>().listen(logs.add);
    addTearDown(logSubscription.cancel);

    final operations = <String>[];
    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        saveAllFiles: () async {
          operations.add('save-all');
          throw StateError('save failed');
        },
        onPubGet: (path, _) async => operations.add('pub-get:$path'),
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    expect(operations, ['save-all']);
    expect(logs, isEmpty);

    final pubGet = web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement;
    expect(pubGet.disabled, isFalse);
  });

  testClient('disables action while busy', (tester) async {
    final completer = Completer<void>();
    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        onPubGet: (_, _) => completer.future,
      ),
    );

    (web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement).click();
    await pumpEventQueue();

    final pubGet = web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement;
    expect(pubGet.disabled, isTrue);

    completer.complete();
    await pumpEventQueue();

    expect(pubGet.disabled, isFalse);
  });

  testClient('ignores another Pub action while one is running', (tester) async {
    final completer = Completer<void>();
    final operations = <String>[];
    tester.pumpComponent(
      createPubspec(
        activeFile: 'pubspec.yaml',
        saveAllFiles: () async => operations.add('save-all'),
        onPubGet: (path, _) async {
          operations.add('pub-get:$path');
          await completer.future;
        },
      ),
    );

    final pubGet = web.document.querySelector('[aria-label="Pub get"]')! as web.HTMLButtonElement;
    pubGet.click();
    await pumpEventQueue();
    pubGet.click();
    await pumpEventQueue();

    expect(operations, ['save-all', 'pub-get:']);

    completer.complete();
    await pumpEventQueue();
  });
}
