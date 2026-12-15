// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'package:dartpad_frontend/features/shared/pub_hosted_url.dart';
import 'package:test/test.dart';
import 'package:web/web.dart' as web;

void main() {
  group('parsePubHostedUrl', () {
    test('normalizes valid http and https URLs', () {
      expect(parsePubHostedUrl('https://pub.example.com'), Uri.parse('https://pub.example.com'));
      expect(parsePubHostedUrl('https://pub.example.com/'), Uri.parse('https://pub.example.com'));
      expect(parsePubHostedUrl('  https://pub.example.com/  '), Uri.parse('https://pub.example.com'));
      expect(parsePubHostedUrl('http://localhost:8080'), Uri.parse('http://localhost:8080'));
      expect(parsePubHostedUrl('https://mirror.example.com/pub'), Uri.parse('https://mirror.example.com/pub/'));
      expect(parsePubHostedUrl('https://mirror.example.com/pub/'), Uri.parse('https://mirror.example.com/pub/'));
    });

    for (final invalid in [
      '',
      'pub.example.com',
      'ftp://pub.example.com',
      'javascript:alert(1)',
      'https://',
      'https://user:pass@pub.example.com',
      'https://pub.example.com?foo=bar',
      'https://pub.example.com#frag',
    ]) {
      test('rejects invalid URL "$invalid"', () {
        expect(() => parsePubHostedUrl(invalid), throwsFormatException);
      });
    }
  });

  group('pubPackageMetadataUri', () {
    test('builds metadata URI for root and path-prefixed repositories', () {
      expect(
        pubPackageMetadataUri(Uri.https('pub.dev'), 'demo'),
        Uri.https('pub.dev', '/api/packages/demo'),
      );
      expect(
        pubPackageMetadataUri(Uri.parse('https://pub.example.com/'), 'demo'),
        Uri.parse('https://pub.example.com/api/packages/demo'),
      );
      expect(
        pubPackageMetadataUri(Uri.parse('https://mirror.example.com/pub/'), 'demo'),
        Uri.parse('https://mirror.example.com/pub/api/packages/demo'),
      );
      expect(
        pubPackageMetadataUri(Uri.parse('http://localhost:8080/mirror'), 'demo'),
        Uri.parse('http://localhost:8080/mirror/api/packages/demo'),
      );
    });
  });

  group('configuredPubHostedUrl', () {
    test('returns null when no meta tag is present', () {
      expect(configuredPubHostedUrl(), isNull);
    });

    test('reads and normalizes meta tag in document.head', () {
      final meta = _addMeta(web.document.head!, 'https://pub.example.com/');
      addTearDown(() => web.document.head!.removeChild(meta));

      expect(configuredPubHostedUrl(), Uri.parse('https://pub.example.com'));
    });

    test('treats blank meta content as unset', () {
      final meta = _addMeta(web.document.head!, '   ');
      addTearDown(() => web.document.head!.removeChild(meta));

      expect(configuredPubHostedUrl(), isNull);
    });

    test('ignores meta tags outside document.head', () {
      final meta = _addMeta(web.document.body!, 'https://evil.example.com');
      addTearDown(() => web.document.body!.removeChild(meta));

      expect(configuredPubHostedUrl(), isNull);
    });

    test('throws FormatException for an invalid meta tag value', () {
      final meta = _addMeta(web.document.head!, 'not-a-valid-url');
      addTearDown(() => web.document.head!.removeChild(meta));

      expect(configuredPubHostedUrl, throwsFormatException);
    });
  });
}

web.HTMLMetaElement _addMeta(web.Element parent, String content) {
  final meta = web.document.createElement('meta') as web.HTMLMetaElement
    ..name = pubHostedUrlMetaName
    ..content = content;
  parent.appendChild(meta);
  return meta;
}
