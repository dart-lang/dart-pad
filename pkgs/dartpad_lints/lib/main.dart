// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';

import 'src/avoid_raw_z_index_rule.dart';

/// The entrypoint the analysis server loads for this plugin.
final plugin = DartpadLintsPlugin();

/// Registers the lint rules specific to the DartPad workspace.
final class DartpadLintsPlugin extends Plugin {
  @override
  String get name => 'DartPad lints';

  @override
  void register(PluginRegistry registry) {
    registry.registerLintRule(AvoidRawZIndexRule());
  }
}
