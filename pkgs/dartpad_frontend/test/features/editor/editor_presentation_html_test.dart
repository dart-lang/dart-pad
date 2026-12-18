// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:dartpad_frontend/features/editor/editor_presentation_html.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

final class _ImageWorkspace implements WorkspaceResourceApi {
  _ImageWorkspace(this.files);

  final Map<String, Uint8List> files;
  final List<String> readCalls = [];
  Completer<void>? readGate;

  @override
  Future<Uint8List> readFileAsBytes(String path) async {
    readCalls.add(path);
    await readGate?.future;
    final bytes = files[path];
    if (bytes == null) {
      throw StateError('Missing file: $path');
    }
    return bytes;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final svgBytes = Uint8List.fromList('<svg xmlns="http://www.w3.org/2000/svg" width="2" height="2"/>'.codeUnits);
  final pngBytes = Uint8List.fromList(const [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);

  test('strips non-external image attributes synchronously and hardens all images', () {
    final container = web.HTMLDivElement();
    final workspace = _ImageWorkspace(const {})..readGate = Completer<void>();

    unawaited(
      renderPresentationHtml(
        container,
        renderMarkdown('''
![Local](assets/logo.png)
![External](https://example.invalid/logo.png)
![ProtocolRelative](//example.invalid/banner.png)
<picture>
  <source srcset="assets/logo.webp 1x, assets/logo@2x.webp 2x">
  <source srcset="https://example.invalid/logo.png 1x">
  <img src="assets/fallback.svg" alt="Fallback">
</picture>
<img src="" alt="Empty src">
'''),
        sourcePath: 'README.md',
        projectRoot: '',
        workspaceResourceApi: workspace,
        isCancelled: () => false,
      ),
    );

    final images = container.querySelectorAll('img');
    final externalImg = images.item(1)! as web.Element;
    final protocolRelativeImg = images.item(2)! as web.Element;
    final pictureFallbackImg = images.item(3)! as web.Element;
    final emptySrcImg = images.item(4)! as web.Element;
    expect((images.item(0)! as web.Element).hasAttribute('src'), isFalse);
    expect(externalImg.getAttribute('src'), 'https://example.invalid/logo.png');
    expect(externalImg.getAttribute('referrerpolicy'), 'no-referrer');
    expect(externalImg.getAttribute('loading'), 'lazy');
    expect(protocolRelativeImg.getAttribute('src'), '//example.invalid/banner.png');
    expect(protocolRelativeImg.getAttribute('referrerpolicy'), 'no-referrer');
    expect(pictureFallbackImg.hasAttribute('src'), isFalse);
    expect(pictureFallbackImg.getAttribute('referrerpolicy'), 'no-referrer');
    expect(pictureFallbackImg.getAttribute('loading'), 'lazy');
    expect(emptySrcImg.hasAttribute('src'), isFalse);

    final sources = container.querySelectorAll('source');
    expect((sources.item(0)! as web.Element).hasAttribute('srcset'), isFalse);
    expect((sources.item(1)! as web.Element).getAttribute('srcset'), 'https://example.invalid/logo.png 1x');
  });

  test('resolves relative, encoded, and root-relative workspace images', () async {
    final workspace = _ImageWorkspace({
      'example/docs/My Logo.SVG': svgBytes,
      'example/assets/icon.png': pngBytes,
    });
    final container = web.HTMLDivElement();

    await renderPresentationHtml(
      container,
      renderMarkdown('''
![First](My%20Logo.SVG?raw=true#dark)
![Root](/assets/icon.png)

<picture>
  <source srcset="assets/local.webp 1x, https://example.invalid/logo.png 2x">
  <img src="/assets/icon.png" alt="Fallback">
</picture>
'''),
      sourcePath: 'example/docs/README.md',
      projectRoot: 'example',
      workspaceResourceApi: workspace,
      isCancelled: () => false,
    );

    final images = container.querySelectorAll('img');
    final expectedSvg = 'data:image/svg+xml;base64,${base64Encode(svgBytes)}';
    final expectedPng = 'data:image/png;base64,${base64Encode(pngBytes)}';
    expect((images.item(0)! as web.Element).getAttribute('src'), expectedSvg);
    expect((images.item(1)! as web.Element).getAttribute('src'), expectedPng);
    expect(container.querySelector('picture source')!.hasAttribute('srcset'), isFalse);
    expect(container.querySelector('picture img')!.getAttribute('src'), expectedPng);
  });

  test('ignores missing, empty, unsupported, and escaping workspace image paths', () async {
    final workspace = _ImageWorkspace({
      'outside.png': pngBytes,
      'example/empty.png': Uint8List(0),
      'example/doc.pdf': pngBytes,
    });
    final container = web.HTMLDivElement();

    await renderPresentationHtml(
      container,
      renderMarkdown('''
![Escaping](../../outside.png)
![Missing](missing.png)
![Empty](empty.png)
![Unsupported](doc.pdf)
'''),
      sourcePath: 'example/README.md',
      projectRoot: 'example',
      workspaceResourceApi: workspace,
      isCancelled: () => false,
    );

    final images = container.querySelectorAll('img');
    for (var i = 0; i < images.length; i++) {
      expect((images.item(i)! as web.Element).hasAttribute('src'), isFalse, reason: 'img $i');
    }
    expect(workspace.readCalls, isNot(contains('outside.png')));
    expect(workspace.readCalls, isNot(contains('example/doc.pdf')));
  });

  test('does not mutate DOM when cancelled before reads complete', () async {
    final workspace = _ImageWorkspace({'assets/logo.png': pngBytes})..readGate = Completer<void>();
    var cancelled = false;
    final container = web.HTMLDivElement();

    final loading = renderPresentationHtml(
      container,
      renderMarkdown('![Logo](assets/logo.png)'),
      sourcePath: 'README.md',
      projectRoot: '',
      workspaceResourceApi: workspace,
      isCancelled: () => cancelled,
    );
    await Future<void>.delayed(Duration.zero);
    cancelled = true;
    workspace.readGate!.complete();
    await loading;

    expect(container.querySelector('img')!.hasAttribute('src'), isFalse);
  });
}
