// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:dartpad/dartpad.dart';
import 'package:dartpad_frontend/app.dart';
import 'package:dartpad_frontend/features/shared/sdk_info.dart';
import 'package:dartpad_frontend/features/workspace/data/workspace_repository.dart';
import 'package:dartpad_frontend/sdks.g.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:logging/logging.dart';
import 'package:web/web.dart' as web;

import '../../project_fixture.dart';
import '../../worker_fixture.dart';
import 'persistence_fixture.dart';

void main() {
  TestWorker.captureAssetBaseUrl();
  setUpAll(() async {
    final script = web.document.createElement('script') as web.HTMLScriptElement;
    final loaded = web.EventStreamProviders.loadEvent.forTarget(script).first;
    script.src = 'packages/codemirror_dart/assets/codemirror-dart.bundle.min.js';
    web.document.head!.appendChild(script);
    await loaded;
  });

  late MemoryProjectStore store;
  late List<WorkspaceRepository> repositories;
  late int sourceLoads;
  setUp(() {
    store = MemoryProjectStore(savedProject(query: '', sessionId: 1));
    repositories = [];
    sourceLoads = 0;
  });
  tearDown(() => web.window.localStorage.removeItem('dartpad:sample'));

  App app(String query, {List<TestWorker>? workers}) => App(
    initialUri: Uri.parse(query),
    projectStore: store,
    loadSource: (_) async {
      sourceLoads++;
      return testProjectContents({'lib/main.dart': 'void main() { print("fresh"); }'});
    },
    createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
      final repository = WorkspaceRepository(
        events: events,
        sdk: sdk,
        taskStatus: taskStatus,
        workspaceResourceApi: localApi!,
        dartpad: workers?[repositories.length].dartpad,
        workspaceFuture: Completer<Workspace>().future,
        readyWorkspaceFuture: Future.error(StateError('Test worker unavailable')),
      );
      repositories.add(repository);
      return repository;
    },
  );

  testClient('session id restores its saved entry without loading source', (tester) async {
    final latest = await store.create(savedProject(query: '', text: 'most recent', sessionId: 1));
    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    expect(sourceLoads, 0);
    expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), 'most recent');
    expect(await repositories.single.workspaceResourceApi.folderExist('empty'), isTrue);
    expect(store.entries, hasLength(2));
    expect(store.state, same(store.entries[latest.id]!.state));
  });

  testClient('session id restores its saved entry over the remembered sample', (tester) async {
    web.window.localStorage.setItem('dartpad:sample', 'dart');
    await store.create(savedProject(query: '', text: 'most recent', sessionId: 1));
    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    expect(sourceLoads, 0);
    expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), 'most recent');
  });

  testClient('session restore takes precedence over source-relative file options', (tester) async {
    web.window.localStorage.setItem('dartpad:sample', 'dart');
    await store.create(savedProject(query: '', text: 'saved project', sessionId: 1));
    tester.pumpComponent(app('?file=lib/main.dart&s=1'));
    await pumpEventQueue();
    expect(sourceLoads, 0);
    expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), 'saved project');
  });

  testClient('restoring a session saved with another SDK shows no notice', (tester) async {
    final currentSdk = availableSdks.firstWhere((sdk) => !sdk.isFlutter);
    final olderSdk = SdkInfo(
      id: currentSdk.id,
      name: currentSdk.name,
      path: currentSdk.path,
      dartVersion: '3.12.0',
    );
    await store.create(savedProject(query: '', text: 'older sdk work', sdk: olderSdk, sessionId: 1));
    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), 'older sdk work');
    expect(web.document.querySelector('.persistence-notice'), isNull);
  });

  testClient('restores a project saved with Flutter main using Flutter stable', (tester) async {
    const removedSdk = SdkInfo(
      id: 'flutter-main',
      name: 'Flutter',
      path: 'dartpad/flutter-main/',
      dartVersion: '3.15.0',
      flutterVersion: '3.51.0',
      channel: 'main',
    );
    await store.create(savedProject(query: '', text: 'saved work', sdk: removedSdk, sessionId: 1));
    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    expect(repositories.single.sdk.id, 'flutter');
    expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), 'saved work');
  });

  for (final channel in ['beta', 'main']) {
    testClient('restores the $channel channel after its SDK version advances', (tester) async {
      final currentSdk = availableSdks.singleWhere((sdk) => !sdk.isFlutter && sdk.channel == channel);
      final olderSdk = SdkInfo(
        id: currentSdk.id,
        name: currentSdk.name,
        path: currentSdk.path,
        dartVersion: '3.12.0',
        channel: channel,
      );
      await store.create(savedProject(query: '', sdk: olderSdk, sessionId: 1));
      tester.pumpComponent(app('?s=1'));
      await pumpEventQueue();
      expect(repositories.single.sdk, currentSdk);
      expect(repositories.single.sdk.channel, channel);
      expect(sourceLoads, 0);
    });
  }

  testClient('theme-only query with session id restores its saved entry', (tester) async {
    final latest = await store.create(savedProject(query: '', text: 'most recent', sessionId: 1));
    tester.pumpComponent(app('?theme=dark&s=1'));
    await pumpEventQueue();
    expect(sourceLoads, 0);
    expect(await repositories.single.workspaceResourceApi.readFileAsText('lib/main.dart'), 'most recent');
    expect(store.entries, hasLength(2));
    expect(store.state, same(store.entries[latest.id]!.state));
  });

  testClient('matching URL saves fresh work immediately without blocking', (tester) async {
    final workers = [await TestWorker.start(), await TestWorker.start()];
    for (final worker in workers) {
      addTearDown(worker.dispose);
    }
    tester.pumpComponent(app('?sample=counter', workers: workers));
    await pumpEventQueue();
    expect(sourceLoads, 1);
    expect(store.entries, hasLength(2));
    expect(web.document.querySelector('dialog'), isNull);
    expect(web.document.querySelector('.app-shell')!.hasAttribute('inert'), isFalse);
    expect(web.document.querySelector('.cm-content')!.textContent, contains('fresh'));

    final freshId = store.entries.keys.singleWhere((id) => id != 'saved');
    await repositories.single.workspaceResourceApi.writeFileFromText('lib/main.dart', 'edited fresh project');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(String.fromCharCodes(store.entries[freshId]!.state.files['lib/main.dart']!), 'edited fresh project');
    expect(store.entries, hasLength(2));
  });

  testClient('cleanup errors are logged rather than escaping after unmount', (tester) async {
    final records = <LogRecord>[];
    final subscription = Logger('App').onRecord.listen(records.add);
    addTearDown(subscription.cancel);
    tester.pumpComponent(app('?sample=counter'));
    await pumpEventQueue();
    final failure = StateError('close failed');
    store.closeError = failure;
    tester.binding.detachRootComponent();
    await store.closed.future.timeout(const Duration(seconds: 3));
    await pumpEventQueue();
    expect(store.closes, 1);
    expect(records.where((record) => identical(record.error, failure)).single.message, 'App cleanup failed.');
  });

  testClient('different query creates a new entry', (tester) async {
    tester.pumpComponent(app('?sample=flame-game'));
    await pumpEventQueue();
    expect(store.entries, hasLength(2));
    expect(String.fromCharCodes(store.state!.files['lib/main.dart']!), contains('fresh'));
    expect(String.fromCharCodes(store.entries['saved']!.state.files['lib/main.dart']!), contains('previous work'));
  });

  final sourcedQueries = {
    'sample': '?sample=counter',
    'gist': '?gist=abc123',
    'id': '?id=abc123',
    'package': '?package=some_pkg',
    'url': '?${Uri(queryParameters: {'url': 'https://example.com/project.tar.gz'}).query}',
  };
  for (final MapEntry(key: sourceKind, value: query) in sourcedQueries.entries) {
    testClient('mints a session id and writes it into the URL for a $sourceKind source', (tester) async {
      final originalUrl = web.window.location.href;
      addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
      tester.pumpComponent(app(query));
      await pumpEventQueue();
      final params = Uri.parse(web.window.location.href).queryParameters;
      expect(params['s'], '1');
      expect(params[sourceKind], Uri.parse(query).queryParameters[sourceKind]);
    });
  }

  for (final panelQuery in [
    'panels=+console,-problems',
    'panels=%20+console%20,%20-problems%20',
    'panels=%20%2Bconsole%20,%20-problems%20',
    'panels=%20+console%20&panels=%20-problems%20',
  ]) {
    testClient('session URL retains panel hints and restores edits: $panelQuery', (tester) async {
      final originalUrl = web.window.location.href;
      addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
      store = MemoryProjectStore();
      tester.pumpComponent(app('?sample=counter&$panelQuery'));
      await pumpEventQueue();
      final sessionQuery = web.window.location.search;
      expect(Uri.parse(sessionQuery).queryParameters['s'], '1');
      expect(sourceLoads, 1);
      expect(
        web.document.querySelector('.bottom-panel [role="tab"][aria-selected="true"]')!.textContent,
        startsWith('Console'),
      );
      await repositories.single.workspaceResourceApi.writeFileFromText('lib/main.dart', 'edited project');
      tester.binding.detachRootComponent();
      await store.closed.future.timeout(const Duration(seconds: 3));
      await pumpEventQueue();

      tester.pumpComponent(app(sessionQuery));
      await pumpEventQueue();
      expect(sourceLoads, 1);
      expect(store.entries, hasLength(1));
      expect(await repositories.last.workspaceResourceApi.readFileAsText('lib/main.dart'), 'edited project');
      expect(
        web.document.querySelector('.bottom-panel [role="tab"][aria-selected="true"]')!.textContent,
        startsWith('Console'),
      );
    });
  }

  testClient('increments the minted session id for repeated loads of the same sourced URL', (tester) async {
    final originalUrl = web.window.location.href;
    addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
    tester.pumpComponent(app('?sample=counter'));
    await pumpEventQueue();
    expect(Uri.parse(web.window.location.href).queryParameters['s'], '1');

    // Re-opening the same sourced URL without its `s` session id (e.g. a second
    // tab, modeled here as a fresh App instance over the same store) must
    // not reuse the first session id.
    tester.pumpComponent(app('?sample=counter'));
    await pumpEventQueue();
    expect(Uri.parse(web.window.location.href).queryParameters['s'], '2');
  });

  /// Picks [name] from the `New` menu, as a user switching projects would.
  Future<void> chooseNewExample(String name) async {
    (web.document.querySelector('button[aria-label="New"]')! as web.HTMLElement).click();
    await pumpEventQueue();
    final items = web.document.querySelectorAll('.dropdown-menu-item');
    final item = [
      for (var i = 0; i < items.length; i++) items.item(i)!,
    ].singleWhere((item) => item.textContent!.contains(name));
    (item as web.HTMLElement).click();
  }

  testClient('bare URL mints a session id and reloads it by that id', (
    tester,
  ) async {
    final originalUrl = web.window.location.href;
    addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
    store = MemoryProjectStore();
    tester.pumpComponent(app(''));
    await pumpEventQueue();
    expect(Uri.parse(web.window.location.href).queryParameters['s'], '1');
    await repositories.single.workspaceResourceApi.writeFileFromText(
      'lib/main.dart',
      'bare edit',
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    tester.binding.detachRootComponent();
    await pumpEventQueue();

    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    expect(store.entries, hasLength(1));
    expect(
      await repositories.last.workspaceResourceApi.readFileAsText(
        'lib/main.dart',
      ),
      'bare edit',
    );
  });

  testClient('unknown session id mints a new id and loads the source', (
    tester,
  ) async {
    final originalUrl = web.window.location.href;
    addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
    tester.pumpComponent(app('?sample=counter&s=99')); // 99 is an unknown session id
    await pumpEventQueue();
    expect(sourceLoads, 1);
    expect(Uri.parse(web.window.location.href).queryParameters['s'], '1');
    expect(
      web.document.querySelector('.cm-content')!.textContent,
      contains('fresh'),
    );
  });

  testClient(
    'switching project with New keeps edits and restores them by session id',
    (tester) async {
      final workers = [
        await TestWorker.start(),
        await TestWorker.start(),
        await TestWorker.start(),
      ];
      for (final worker in workers) {
        addTearDown(worker.dispose);
      }
      final originalUrl = web.window.location.href;
      addTearDown(() => web.window.history.replaceState(null, '', originalUrl));
      tester.pumpComponent(app('?sample=counter', workers: workers));
      await pumpEventQueue();
      expect(Uri.parse(web.window.location.href).queryParameters['s'], '1');
      final first = repositories.single;
      await first.workspaceResourceApi.writeFileFromText(
        'lib/main.dart',
        'edited fresh project',
      );
      await Future<void>.delayed(const Duration(milliseconds: 350));

      await chooseNewExample('Dart Snippet');
      await pumpEventQueue();
      expect(sourceLoads, 2);
      expect(repositories, hasLength(2));
      expect(first.isClosed, isTrue);
      expect(workers.first.isClosed, isTrue);
      expect(repositories.last.isClosed, isFalse);
      expect(
        web.document.querySelector('.cm-content')!.textContent,
        contains('fresh'),
      );

      tester.binding.detachRootComponent();
      await pumpEventQueue();
      tester.pumpComponent(app('?sample=counter&s=1', workers: workers));
      await pumpEventQueue();
      expect(sourceLoads, 2);
      expect(repositories, hasLength(3));
      expect(
        await repositories.last.workspaceResourceApi.readFileAsText(
          'lib/main.dart',
        ),
        'edited fresh project',
      );
      expect(
        web.document.querySelector('.cm-content')!.textContent,
        contains('edited fresh project'),
      );
    },
  );

  testClient('unavailable storage loads the source and pauses local saving', (tester) async {
    store.writeError = StateError('storage denied');
    tester.pumpComponent(app(''));
    await pumpEventQueue();
    expect(sourceLoads, 1);
    expect(repositories, hasLength(1));
    expect(web.document.querySelector('.persistence-notice')!.textContent, contains('could not be loaded'));
    expect(store.writes, 0);
  });

  testClient('another tab saving leaves editing enabled and the last autosave wins', (tester) async {
    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    await store.write('saved', savedProject(query: '', text: 'other tab', sessionId: 1));
    web.document.dispatchEvent(web.Event('visibilitychange'));
    await pumpEventQueue();
    expect(web.document.querySelector('dialog'), isNull);
    expect(web.document.querySelector('.app-shell')!.hasAttribute('inert'), isFalse);
    expect(web.document.querySelector('.cm-content')!.textContent, contains('previous work'));

    await repositories.single.workspaceResourceApi.writeFileFromText('lib/main.dart', 'my latest edit');
    await Future<void>.delayed(const Duration(milliseconds: 350));
    expect(String.fromCharCodes(store.entries['saved']!.state.files['lib/main.dart']!), 'my latest edit');
    expect(store.entries, hasLength(1));
    expect(repositories, hasLength(1));
    expect(web.document.querySelector('dialog'), isNull);
    expect(web.document.querySelector('.app-shell')!.hasAttribute('inert'), isFalse);
  });

  testClient('failed restore offers Start fresh and retains the failed entry', (tester) async {
    final files = savedProject(query: '').files;
    final previous = savedProject(
      query: '',
      sessionId: 1,
      files: {...files, 'lib/./main.dart': files['lib/main.dart']!},
    );
    store = MemoryProjectStore(previous);
    tester.pumpComponent(app('?s=1'));
    await pumpEventQueue();
    final failure = web.document.querySelector('.restore-project-failure')!;
    expect(failure.textContent, contains('Restoring your project failed.'));
    expect(store.entries['saved']!.state, same(previous));
    (failure.querySelector('button')! as web.HTMLElement).click();
    await pumpEventQueue();
    expect(sourceLoads, 1);
    expect(web.document.querySelector('.restore-project-failure'), isNull);
    expect(web.document.querySelector('.cm-content')!.textContent, contains('fresh'));
    expect(store.entries['saved']!.state, same(previous));
    expect(store.entries, hasLength(2));
  });

  for (final query in ['?embed=true', '?sample=counter&embed=true']) {
    testClient('embed mode bypasses all history operations: $query', (tester) async {
      final previous = savedProject(query: query);
      store = MemoryProjectStore(previous);
      tester.pumpComponent(app(query));
      await pumpEventQueue();
      expect(sourceLoads, 1);
      expect(repositories, hasLength(1));
      expect(store.reads, 0);
      expect(web.document.querySelector('.app-bar'), isNull);
      expect(web.document.querySelector('dialog'), isNull);
      await repositories.single.workspaceResourceApi.writeFileFromText('lib/main.dart', 'edited in embed');
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      expect(store.writes, 0);
      expect(store.state, same(previous));
      expect(store.closes, 0);
    });
  }
}
