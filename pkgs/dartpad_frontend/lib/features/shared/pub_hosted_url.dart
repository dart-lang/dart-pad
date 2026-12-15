// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:web/web.dart' as web;

/// The default hosted pub repository URL (`https://pub.dev`).
final Uri defaultPubHostedUrl = Uri.https('pub.dev');

/// Name of the `<meta>` tag in `<head>` that configures the hosted pub URL.
const pubHostedUrlMetaName = 'dartpad-pub-hosted-url';

const _pubHostedUrlEnvironment = String.fromEnvironment('PUB_HOSTED_URL');

/// Returns the configured hosted pub repository URL, or `null` when using the
/// default (`pub.dev`).
///
/// Resolution order:
/// 1. `<meta name="dartpad-pub-hosted-url" content="...">` in `document.head`.
/// 2. The compile-time `PUB_HOSTED_URL` define (`-DPUB_HOSTED_URL=...`).
///
/// Release builds using `build.yaml`'s multi-compiler `compilers` map
/// (`dart2wasm` + `dart2js`) ignore `jaspr build --dart-define`, so production
/// deployments should set `<meta name="dartpad-pub-hosted-url">` in
/// `web/index.html`.
///
/// Throws a [FormatException] if a non-empty configured URL is invalid.
Uri? configuredPubHostedUrl() {
  final meta = web.document.head?.querySelector('meta[name="$pubHostedUrlMetaName"]');
  final metaValue = meta?.getAttribute('content')?.trim();
  final raw = (metaValue != null && metaValue.isNotEmpty) ? metaValue : _pubHostedUrlEnvironment.trim();
  if (raw.isEmpty) {
    return null;
  }
  return parsePubHostedUrl(raw);
}

/// Validates and normalizes [hostedUrl] as a hosted pub repository URL.
///
/// Requires an `http` or `https` scheme and a non-empty host, and rejects
/// user-info, query parameters, and fragments. Strips a bare `/` path and
/// ensures non-empty paths end with `/`.
///
/// Throws a [FormatException] if [hostedUrl] is invalid.
Uri parsePubHostedUrl(String hostedUrl) {
  final trimmed = hostedUrl.trim();
  final Uri uri;
  try {
    uri = Uri.parse(trimmed);
  } on FormatException catch (error) {
    throw FormatException('Invalid pub hosted URL "$trimmed": ${error.message}', error.source, error.offset);
  }
  if (!uri.hasScheme || (uri.scheme != 'http' && uri.scheme != 'https')) {
    throw FormatException('Invalid pub hosted URL "$trimmed": scheme must be http or https.', trimmed);
  }
  if (!uri.hasAuthority || uri.host.isEmpty) {
    throw FormatException('Invalid pub hosted URL "$trimmed": must include a host.', trimmed);
  }
  if (uri.userInfo.isNotEmpty) {
    throw FormatException('Invalid pub hosted URL "$trimmed": user-info is not supported.', trimmed);
  }
  if (uri.hasQuery) {
    throw FormatException('Invalid pub hosted URL "$trimmed": query parameters are not supported.', trimmed);
  }
  if (uri.hasFragment) {
    throw FormatException('Invalid pub hosted URL "$trimmed": fragments are not supported.', trimmed);
  }
  var normalized = uri.normalizePath();
  if (normalized.path == '/') {
    normalized = normalized.replace(path: '');
  } else if (normalized.path.isNotEmpty && !normalized.path.endsWith('/')) {
    normalized = normalized.replace(path: '${normalized.path}/');
  }
  return normalized;
}

/// Builds the pub v2 package metadata endpoint URI for [packageName] under
/// [pubHostedUrl].
Uri pubPackageMetadataUri(Uri pubHostedUrl, String packageName) => pubHostedUrl.replace(
  pathSegments: [
    ...pubHostedUrl.pathSegments.where((segment) => segment.isNotEmpty),
    'api',
    'packages',
    packageName,
  ],
);
