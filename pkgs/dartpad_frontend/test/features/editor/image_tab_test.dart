// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/features/editor/components/image_preview.dart';
import 'package:dartpad_frontend/features/editor/image/image_tab.dart';
import 'package:dartpad_frontend/features/shared/supported_file_types.dart';
import 'package:jaspr/jaspr.dart';
import 'package:jaspr_test/client_test.dart';
import 'package:web/web.dart' as web;

final class _Workspace implements WorkspaceResourceApi {
  _Workspace(this.bytes) : _files = null;
  _Workspace.files(Map<String, Uint8List> files) : bytes = Uint8List(0), _files = files;

  final Uint8List bytes;
  final Map<String, Uint8List>? _files;
  final Map<String, Completer<void>> gates = {};

  @override
  Future<Uint8List> readFileAsBytes(String path) async {
    await gates[path]?.future;
    final files = _files;
    if (files == null) {
      return bytes;
    }
    return files[path]!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const supportedFormats = {
    'logo.png': 'image/png',
    'logo.JPG': 'image/jpeg',
    'logo.Jpeg': 'image/jpeg',
    'logo.gif': 'image/gif',
    'logo.ICO': 'image/x-icon',
    'logo.svg': 'image/svg+xml',
    'logo.webp': 'image/webp',
  };

  test('recognizes exactly the supported image formats case-insensitively', () {
    expect(
      supportedImageExtensions,
      supportedFormats.keys.map((path) => path.substring(path.lastIndexOf('.')).toLowerCase()).toSet(),
    );

    for (final entry in supportedFormats.entries) {
      expect(isPreviewableImageFile(entry.key), isTrue, reason: entry.key);
      expect(isSupportedFile(entry.key), isTrue, reason: entry.key);
      expect(imageMimeTypeForPath(entry.key), entry.value);
    }

    for (final path in ['logo.bmp', 'logo.avif', 'logo.pdf']) {
      expect(isPreviewableImageFile(path), isFalse, reason: path);
      expect(isSupportedFile(path), isFalse, reason: path);
      expect(imageMimeTypeForPath(path), isNull);
    }
  });

  test('image tab adapter creates read-only tabs only for supported images', () async {
    final workspace = _Workspace(Uint8List(0));
    final adapter = ImageTabAdapter(workspaceResourceApi: workspace);

    for (final path in supportedFormats.keys) {
      final tab = await adapter.createWorkspaceTab(path);
      expect(tab, isA<ImageTab>(), reason: path);
      expect(tab!.hasUnsavedChanges, isFalse);
      expect(tab.build(), isA<ImagePreview>());
    }

    expect(await adapter.createWorkspaceTab('logo.bmp'), isNull);
    expect(await adapter.createWorkspaceTab('logo.avif'), isNull);
  });

  testClient('renders workspace bytes as a MIME-correct data URL', (tester) async {
    tester.pumpComponent(
      ImagePreview(
        path: 'assets/logo.svg',
        workspaceResourceApi: _Workspace(Uint8List.fromList('<svg/>'.codeUnits)),
      ),
    );
    await pumpEventQueue();

    final image = web.document.querySelector('.image-preview-element')!;
    expect(image.getAttribute('src'), 'data:image/svg+xml;base64,PHN2Zy8+');
  });

  testClient('shows error for empty image files and ignores stale loads on path change', (tester) async {
    final workspace = _Workspace.files({
      'assets/empty.png': Uint8List(0),
      'assets/slow.svg': Uint8List.fromList('<svg id="slow"/>'.codeUnits),
      'assets/fast.svg': Uint8List.fromList('<svg id="fast"/>'.codeUnits),
    });
    workspace.gates['assets/slow.svg'] = Completer<void>();
    final path = ValueNotifier('assets/empty.png');
    addTearDown(() async {
      tester.binding.detachRootComponent();
      await pumpEventQueue();
      path.dispose();
    });

    tester.pumpComponent(
      ValueListenableBuilder(
        listenable: path,
        builder: (_, currentPath) => ImagePreview(path: currentPath, workspaceResourceApi: workspace),
      ),
    );
    await pumpEventQueue();
    expect(web.document.querySelector('.image-preview-status.error')?.textContent, 'Could not load image.');

    path.value = 'assets/slow.svg';
    await Future<void>.delayed(Duration.zero);
    path.value = 'assets/fast.svg';
    await pumpEventQueue();

    workspace.gates['assets/slow.svg']!.complete();
    await pumpEventQueue();

    final image = web.document.querySelector('.image-preview-element')!;
    expect(image.getAttribute('src'), 'data:image/svg+xml;base64,PHN2ZyBpZD0iZmFzdCIvPg==');
  });
}
