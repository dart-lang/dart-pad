// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:dartpad/dartpad.dart';
import 'package:dartpad_frontend/app.dart';
import 'package:dartpad_frontend/features/shared/components/shortcut_definitions.dart';
import 'package:dartpad_frontend/features/workspace/data/workspace_repository.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

import '../../project_fixture.dart';
import '../persistence/persistence_fixture.dart';

Map<String, String> _decodeTextFiles(Uint8List bytes) {
  final tarBytes = const GZipDecoder().decodeBytes(bytes);
  final archive = TarDecoder().decodeBytes(tarBytes);
  return {
    for (final file in archive.files)
      if (file.isFile) file.name: utf8.decode(file.readBytes() ?? const []),
  };
}

void main() {
  setUpAll(() async {
    final script = web.document.createElement('script') as web.HTMLScriptElement;
    final loaded = web.EventStreamProviders.loadEvent.forTarget(script).first;
    script.src = 'packages/codemirror_dart/assets/codemirror-dart.bundle.min.js';
    web.document.head!.appendChild(script);
    await loaded;
  });

  group('App archive export', () {
    late MemoryProjectStore store;
    late String initialHref;

    setUp(() {
      initialHref = web.window.location.href;
      store = MemoryProjectStore();
    });

    tearDown(() {
      web.window.history.replaceState(null, '', initialHref);
    });

    App buildApp(
      ClientTester tester, {
      required void Function(String fileName, Uint8List bytes) downloadArchive,
    }) {
      addTearDown(() async {
        tester.binding.detachRootComponent();
        await pumpEventQueue();
      });
      return App(
        initialUri: Uri.parse(''),
        projectStore: store,
        downloadFile: downloadArchive,
        loadSource: (_) async => testProjectContents({
          'pubspec.yaml': 'name: counter_demo\n',
          'lib/main.dart': 'void main() { print("initial"); }',
        }),
        createRepository: ({required events, required sdk, required taskStatus, localApi, deferWorker = false}) {
          return WorkspaceRepository(
            events: events,
            sdk: sdk,
            taskStatus: taskStatus,
            workspaceResourceApi: localApi!,
            workspaceFuture: Completer<Workspace>().future,
            // Reject after a microtask so initialization completes cleanly without a real worker.
            readyWorkspaceFuture: Future<Workspace>.error(StateError('Test worker unavailable')),
          );
        },
      );
    }

    Future<web.HTMLButtonElement> openExportItem() async {
      final moreButton = web.document.querySelector('[aria-label="More options"]')! as web.HTMLButtonElement;
      moreButton.click();
      await pumpEventQueue();
      final items = web.document.querySelectorAll('nav.dropdown-menu .dropdown-menu-item');
      final exportItem = items.item(items.length - 1)! as web.HTMLButtonElement;
      expect(exportItem.textContent, 'Export Project');
      return exportItem;
    }

    testClient('saves dirty edits and downloads current workspace as .tar.gz', (tester) async {
      String? downloadedName;
      Uint8List? downloadedBytes;

      tester.pumpComponent(
        buildApp(
          tester,
          downloadArchive: (name, bytes) {
            downloadedName = name;
            downloadedBytes = bytes;
          },
        ),
      );
      await pumpEventQueue();

      final exportButton = await openExportItem();
      expect(exportButton.disabled, isFalse);

      // Edit the open CodeMirror tab to verify unsaved changes are flushed before export.
      final cmLine = web.document.querySelector('.cm-content .cm-line')!;
      cmLine.textContent = '${cmLine.textContent} // edited';
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await pumpEventQueue();

      exportButton.click();
      await pumpEventQueue();

      expect(downloadedName, 'counter_demo.tar.gz');
      expect(downloadedBytes, isNotNull);
      final files = _decodeTextFiles(downloadedBytes!);
      expect(files['pubspec.yaml'], 'name: counter_demo\n');
      expect(files['lib/main.dart'], contains('// edited'));
    });

    testClient('shows error toast when download fails', (tester) async {
      tester.pumpComponent(
        buildApp(
          tester,
          downloadArchive: (_, _) => throw StateError('download failed'),
        ),
      );
      await pumpEventQueue();

      final exportButton = await openExportItem();
      exportButton.click();
      await pumpEventQueue();

      final toast = web.document.querySelector('.editor-error-toast');
      expect(toast, isNotNull);
      expect(toast!.textContent, contains('Could not export project archive.'));
      expect((await openExportItem()).disabled, isFalse);
    });

    testClient('exports the project from the command palette without a shortcut', (tester) async {
      String? downloadedName;
      Uint8List? downloadedBytes;

      tester.pumpComponent(
        buildApp(
          tester,
          downloadArchive: (name, bytes) {
            downloadedName = name;
            downloadedBytes = bytes;
          },
        ),
      );
      await pumpEventQueue();

      web.document.dispatchEvent(
        web.KeyboardEvent(
          'keydown',
          web.KeyboardEventInit(key: 'k', ctrlKey: !isMac, metaKey: isMac, bubbles: true, cancelable: true),
        ),
      );
      await pumpEventQueue();

      final input = web.document.querySelector('.command-palette-input')! as web.HTMLInputElement;
      input.value = 'export project';
      input.dispatchEvent(web.Event('input', web.EventInit(bubbles: true)));
      await pumpEventQueue();

      final items = web.document.querySelectorAll('.command-palette-item');
      expect(items.length, 1);
      final exportItem = items.item(0)! as web.HTMLElement;
      expect(exportItem.querySelector('.command-palette-item-title')!.textContent, 'Export Project');
      expect(exportItem.querySelector('.command-palette-item-shortcut'), isNull);
      exportItem.click();
      await pumpEventQueue();

      expect(web.document.querySelector('.command-palette'), isNull);
      expect(downloadedName, 'counter_demo.tar.gz');
      expect(downloadedBytes, isNotNull);
      expect(_decodeTextFiles(downloadedBytes!)['lib/main.dart'], 'void main() { print("initial"); }');
    });
  });
}
