// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:web/web.dart' as web;

import 'examples.g.dart';

const _key = 'dartpad:sample';

String? readRememberedSample() {
  try {
    final storage = web.window.localStorage;
    final sampleId = storage.getItem(_key);
    if (sampleId != null && Examples.getById(sampleId) == null) {
      // Do not revive a removed sample if it is later added back to the catalog.
      storage.removeItem(_key);
      return null;
    }
    return sampleId;
  } catch (_) {
    return null;
  }
}

void rememberSample(String sampleId) {
  try {
    web.window.localStorage.setItem(_key, sampleId);
  } catch (_) {
    return;
  }
}
