// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

@TestOn('browser')
library;

import 'dart:convert';

import 'package:dartpad_frontend/features/shared/gzip/gzip.dart';
import 'package:test/test.dart';

void main() {
  test('round-trips data through gzipEncoder and gzipDecoder', () async {
    final input = utf8.encode('hello gzip ' * 100);
    final compressed = await gzipEncoder.bind(Stream.value(input)).expand((c) => c).toList();
    final restored = await gzipDecoder.bind(Stream.value(compressed)).expand((c) => c).toList();
    expect(restored, input);
  });

  test('encodes unmodifiable byte views such as those emitted by package:tar', () async {
    final input = utf8.encode('unmodifiable');
    final compressed = await gzipEncoder.bind(Stream.value(input.asUnmodifiableView())).expand((c) => c).toList();
    final restored = await gzipDecoder.bind(Stream.value(compressed)).expand((c) => c).toList();
    expect(restored, input);
  });

  for (final (name, converter) in [('encoder', gzipEncoder), ('decoder', gzipDecoder)]) {
    test('$name forwards source errors and closes the output stream', () async {
      final output = converter.bind(Stream<List<int>>.error(StateError('source failed'))).toList();
      await expectLater(
        output.timeout(const Duration(seconds: 5)),
        throwsA(isA<StateError>().having((e) => e.message, 'message', 'source failed')),
      );
    });
  }
}
