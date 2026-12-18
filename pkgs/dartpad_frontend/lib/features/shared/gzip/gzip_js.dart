// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

// Decoder copied from https://github.com/dart-lang/pub/blob/a9ed06f7fb180b39b950aec878d4aa0911b7675e/lib/src/gzip/gzip_js.dart
// and extended with an encoder that shares the same stream plumbing.

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

/// Web implementation of gzipDecoder using the browser's `DecompressionStream`.
Converter<List<int>, List<int>> get gzipDecoder => const BrowserGZipDecoder();

/// Web implementation of gzipEncoder using the browser's `CompressionStream`.
Converter<List<int>, List<int>> get gzipEncoder => const BrowserGZipEncoder();

/// A [Converter] that compresses data as gzip using the browser's
/// `CompressionStream` API.
class BrowserGZipEncoder extends Converter<List<int>, List<int>> {
  const BrowserGZipEncoder();

  @override
  List<int> convert(List<int> input) {
    // The browser's CompressionStream API is asynchronous, so we cannot
    // implement this synchronously.
    throw UnsupportedError('Synchronous gzip encoding is not supported on the web.');
  }

  @override
  Stream<List<int>> bind(Stream<List<int>> stream) {
    final transform = web.CompressionStream('gzip');
    return _pipeThrough(stream, transform.writable, transform.readable);
  }
}

/// A [Converter] that decompresses gzip-compressed data using the browser's
/// `DecompressionStream` API.
class BrowserGZipDecoder extends Converter<List<int>, List<int>> {
  const BrowserGZipDecoder();

  @override
  List<int> convert(List<int> input) {
    // The browser's DecompressionStream API is asynchronous, so we cannot
    // implement this synchronously.
    throw UnsupportedError('Synchronous gzip decoding is not supported on the web.');
  }

  @override
  Stream<List<int>> bind(Stream<List<int>> stream) {
    final transform = web.DecompressionStream('gzip');
    return _pipeThrough(
      stream,
      transform.writable,
      transform.readable,
      isIgnorableError: _isHarmlessPaddingError,
    );
  }

  static bool _isHarmlessPaddingError(Object e) {
    // Some .tar.gz may contain harmless padding, which DecrompressionStream in
    // the browsers are sensitive to. Example:
    // https://pub.dev/api/archives/lints-1.0.1.tar.gz
    final errorMessage = e.toString().toLowerCase();
    // Match the specific EOF padding errors from V8, SpiderMonkey, and WebKit
    return errorMessage.contains('junk found') ||
        errorMessage.contains('unexpected input') ||
        errorMessage.contains('extra bytes');
  }
}

/// Feeds [input] into the [writable] side of a browser transform stream and
/// emits the chunks read from its [readable] side.
///
/// Errors matching [isIgnorableError] are ignored. Only the first other error
/// is forwarded: the browser can report the same failure on both sides, and
/// aborting after an input error can also cause a secondary read error.
/// Write-side failures abort the transform so the readable side settles and the
/// returned stream closes.
Stream<List<int>> _pipeThrough(
  Stream<List<int>> input,
  web.WritableStream writable,
  web.ReadableStream readable, {
  bool Function(Object error)? isIgnorableError,
}) {
  final controller = StreamController<List<int>>();
  var failed = false;
  void fail(Object error, StackTrace stackTrace) {
    if (failed || (isIgnorableError?.call(error) ?? false)) {
      return;
    }
    failed = true;
    controller.addError(error, stackTrace);
  }

  Future<void> readAll() async {
    final reader = readable.getReader() as web.ReadableStreamDefaultReader;
    try {
      while (true) {
        final result = await reader.read().toDart;
        if (result.done) {
          break;
        }
        controller.add((result.value as JSUint8Array).toDart);
      }
    } catch (e, st) {
      fail(e, st);
    } finally {
      reader.releaseLock();
    }
  }

  Future<void> writeAll() async {
    final writer = writable.getWriter();
    try {
      await for (final chunk in input) {
        // Always copy: `toJS` rejects unmodifiable views (e.g. chunks emitted
        // by package:tar) on DDC, which only accepts native typed arrays.
        await writer.write(Uint8List.fromList(chunk).toJS).toDart;
      }
      await writer.close().toDart;
    } catch (e, st) {
      fail(e, st);
      // Without an abort, a failed source would leave the reader waiting forever.
      try {
        await writer.abort().toDart;
      } catch (_) {
        // The transform may already be errored; nothing left to tear down.
      }
    }
  }

  unawaited(() async {
    await Future.wait([readAll(), writeAll()]);
    await controller.close();
  }());
  return controller.stream;
}
