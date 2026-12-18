// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dartpad_frontend/features/startup/analyzer_policy.dart';
import 'package:test/test.dart';

import '../../user_agent_fixture.dart';

void main() {
  for (final (browser, userAgent) in mobileUserAgents) {
    test('analyzer enabled=false for $browser', () {
      setUserAgent(userAgent);
      expect(analyzerEnabledByDefault(), isFalse);
    });
  }

  for (final (browser, userAgent, enabled) in [
    (
      'Mac Safari, including iPads requesting desktop sites',
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15',
      true,
    ),
    (
      'Windows Chrome',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0 Safari/537.36',
      true,
    ),
    (
      'Windows Firefox',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:130.0) Gecko/20100101 Firefox/130.0',
      true,
    ),
    (
      'Windows Edge',
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/130.0 Safari/537.36 Edg/130.0',
      true,
    ),
    (
      'Linux Chrome',
      'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/130.0 Safari/537.36',
      true,
    ),
  ]) {
    test('analyzer enabled=$enabled for $browser', () {
      setUserAgent(userAgent);
      expect(analyzerEnabledByDefault(), enabled);
    });
  }
}
