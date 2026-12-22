// Copyright (c) 2026, the Dart project authors. Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:test/test.dart';
import 'package:web/web.dart' as web;

/// Mobile browser user agents used to test device-dependent behavior.
const mobileUserAgents = <(String, String)>[
  (
    'iPhone Safari',
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Mobile/15E148 Safari/604.1',
  ),
  (
    'iPad Safari',
    'Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 Version/18.0 Safari/604.1',
  ),
  (
    'iPhone Chrome',
    'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 CriOS/130.0 Mobile/15E148 Safari/604.1',
  ),
  (
    'iPad Firefox',
    'Mozilla/5.0 (iPad; CPU OS 18_0 like Mac OS X) AppleWebKit/605.1.15 FxiOS/130.0 Mobile/15E148 Safari/605.1.15',
  ),
  (
    'Android Chrome phone',
    'Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/130.0 Mobile Safari/537.36',
  ),
  (
    'Android Chrome tablet',
    'Mozilla/5.0 (Linux; Android 15; Tablet) AppleWebKit/537.36 Chrome/130.0 Safari/537.36',
  ),
  (
    'Android Firefox',
    'Mozilla/5.0 (Android 15; Mobile; rv:130.0) Gecko/130.0 Firefox/130.0',
  ),
  (
    'Android Edge',
    'Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/130.0 Mobile Safari/537.36 EdgA/130.0',
  ),
];

/// Overrides the browser user agent for one test.
void setUserAgent(String userAgent) {
  final navigator = web.window.navigator;
  final property = 'userAgent'.toJS;
  final original = _getOwnPropertyDescriptor(navigator, property);
  addTearDown(() {
    if (original == null) {
      navigator.delete(property);
    } else {
      _defineProperty(navigator, property, original);
    }
  });
  _defineProperty(navigator, property, {'configurable': true, 'value': userAgent}.jsify() as JSObject);
}

@JS('Object.defineProperty')
external void _defineProperty(JSObject target, JSString property, JSObject descriptor);

@JS('Object.getOwnPropertyDescriptor')
external JSObject? _getOwnPropertyDescriptor(JSObject target, JSString property);
