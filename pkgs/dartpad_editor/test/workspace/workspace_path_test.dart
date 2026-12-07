// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dartpad_editor/dartpad_editor.dart';
import 'package:test/test.dart';

void main() {
  test('relativePathWithinWorkspace accepts only URIs within the workspace', () {
    final cases = <(String, String, String?)>[
      ('file:///workspace/project/lib/main.dart', 'file:///workspace/project/', 'lib/main.dart'),
      ('file:///other/path/main.dart', 'file:///workspace/project/', null),
      ('https://host/workspace/project/main.dart', 'file:///workspace/project/', null),
      ('file:///workspace-extra/main.dart', 'file:///workspace/', null),
    ];

    for (final (uri, workspaceRoot, expected) in cases) {
      expect(
        relativePathWithinWorkspace(
          Uri.parse(uri),
          Uri.parse(workspaceRoot),
        ),
        expected,
      );
    }
  });

  test('normalizeWorkspacePath canonicalizes POSIX paths and the root', () {
    final cases = {
      'lib/main.dart': 'lib/main.dart',
      '.': '',
      '': '',
      'lib//src///main.dart': 'lib/src/main.dart',
      'lib/../src/main.dart': 'src/main.dart',
      'lib/./src/./main.dart': 'lib/src/main.dart',
      '/absolute/path.dart': '/absolute/path.dart',
    };

    for (final MapEntry(key: input, value: expected) in cases.entries) {
      expect(normalizeWorkspacePath(input), expected, reason: 'input: $input');
    }
  });

  test('parentWorkspacePath preserves the empty workspace root', () {
    expect(parentWorkspacePath(''), '');
    expect(parentWorkspacePath('.'), '');
    expect(parentWorkspacePath('lib'), '');
    expect(parentWorkspacePath('lib/src/main.dart'), 'lib/src');
  });

  test('basenameWorkspacePath normalizes before returning the final segment', () {
    expect(basenameWorkspacePath('lib/../web/main.dart'), 'main.dart');
    expect(basenameWorkspacePath('packages/example/.'), 'example');
  });

  test('joinWorkspacePath returns a normalized workspace path', () {
    expect(joinWorkspacePath('', 'lib/main.dart'), 'lib/main.dart');
    expect(joinWorkspacePath('.', 'lib/../web/main.dart'), 'web/main.dart');
    expect(joinWorkspacePath('packages/example/.', 'lib/main.dart'), 'packages/example/lib/main.dart');
  });

  test('isWithinWorkspaceFolder includes the folder and descendants', () {
    expect(isWithinWorkspaceFolder('', ''), isTrue);
    expect(isWithinWorkspaceFolder('lib/main.dart', ''), isTrue);
    expect(isWithinWorkspaceFolder('lib', 'lib'), isTrue);
    expect(isWithinWorkspaceFolder('lib/src/main.dart', 'lib'), isTrue);
    expect(isWithinWorkspaceFolder('library/main.dart', 'lib'), isFalse);
    expect(isWithinWorkspaceFolder('lib', 'lib/src'), isFalse);
  });

  test('isWithinWorkspaceFolder rejects paths outside the workspace', () {
    expect(isWithinWorkspaceFolder('../outside.dart', ''), isFalse);
    expect(isWithinWorkspaceFolder('lib/../../outside.dart', ''), isFalse);
    expect(isWithinWorkspaceFolder('/sdk/lib/core.dart', ''), isFalse);
    expect(isWithinWorkspaceFolder('..hidden/file.dart', ''), isTrue);
    expect(isWithinWorkspaceFolder('../outside/file.dart', '../outside'), isFalse);
  });

  test('rebaseWorkspacePath rebases the folder and its descendants', () {
    expect(rebaseWorkspacePath('lib', 'lib', 'src'), 'src');
    expect(rebaseWorkspacePath('lib/nested/main.dart', 'lib', 'src'), 'src/nested/main.dart');
  });

  test('rebaseWorkspacePath leaves paths outside the source folder unchanged', () {
    expect(rebaseWorkspacePath('library/main.dart', 'lib', 'src'), 'library/main.dart');
  });

  test('resolveWorkspaceUriPath resolves relative and root-relative references within projectRoot', () {
    expect(
      resolveWorkspaceUriPath(Uri.parse('assets/logo.png'), sourcePath: 'README.md', projectRoot: ''),
      'assets/logo.png',
    );
    expect(
      resolveWorkspaceUriPath(Uri.parse('./logo.png'), sourcePath: 'docs/README.md', projectRoot: ''),
      'docs/logo.png',
    );
    expect(
      resolveWorkspaceUriPath(
        Uri.parse('../images/My%20Logo.png?raw=true#dark'),
        sourcePath: 'docs/README.md',
        projectRoot: '',
      ),
      'images/My Logo.png',
    );
    expect(
      resolveWorkspaceUriPath(
        Uri.parse('/assets/logo.png'),
        sourcePath: 'example/docs/README.md',
        projectRoot: 'example',
      ),
      'example/assets/logo.png',
    );
  });

  test('resolveWorkspaceUriPath rejects external, empty, invalid, and escaping URIs', () {
    for (final reference in [
      'https://dart.dev/logo.png',
      'http://example.com/logo.png',
      '//example.com/logo.png',
      'mailto:hello@example.com',
      '#heading',
      '?raw=true',
      '',
      '../../outside.png',
      '../../../outside.png',
      '%2Fassets/logo.png',
      '/%2Foutside.png',
      '%FF.png',
    ]) {
      expect(
        resolveWorkspaceUriPath(
          Uri.parse(reference),
          sourcePath: 'example/docs/README.md',
          projectRoot: 'example',
        ),
        isNull,
        reason: 'reference: $reference',
      );
    }
  });

  test('isExternalHttpUri recognizes http and https URIs with a host', () {
    expect(isExternalHttpUri(Uri.parse('https://dart.dev/logo.png')), isTrue);
    expect(isExternalHttpUri(Uri.parse('http://example.com/logo.png')), isTrue);
    expect(isExternalHttpUri(Uri.parse('https://')), isFalse);
    expect(isExternalHttpUri(Uri.parse('mailto:hello@example.com')), isFalse);
    expect(isExternalHttpUri(Uri.parse('assets/logo.png')), isFalse);
    expect(isExternalHttpUri(Uri.parse('//example.com/logo.png')), isFalse);
  });
}
