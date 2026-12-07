// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:web/web.dart' as web;

const _key = 'dartpad:sample';

String? readRememberedSample() {
  try {
    return web.window.localStorage.getItem(_key);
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
