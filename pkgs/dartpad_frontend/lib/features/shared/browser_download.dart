// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Signature of [downloadBytes], injectable so tests can capture downloads.
typedef DownloadBytes = void Function(String fileName, Uint8List bytes);

/// Triggers a browser download of [bytes] as [fileName].
void downloadBytes(String fileName, Uint8List bytes, {String mimeType = 'application/octet-stream'}) {
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = fileName
    ..style.display = 'none';
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  // Defer revoking so browsers finish initiating the download before the URL expires.
  Timer(const Duration(seconds: 1), () => web.URL.revokeObjectURL(url));
}
