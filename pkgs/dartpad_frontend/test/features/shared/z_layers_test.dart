// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:dartpad_frontend/features/shared/z_layers.dart';
import 'package:jaspr/dom.dart';
import 'package:test/test.dart';

int _indexOf(ZIndex layer) => int.parse(layer.value);

void _expectStrictlyIncreasing(List<(String, ZIndex)> layers) {
  for (final (name, layer) in layers) {
    expect(
      int.tryParse(layer.value),
      isNotNull,
      reason: '$name must have an integer z-index, got "${layer.value}"',
    );
  }
  for (var i = 1; i < layers.length; i++) {
    final (lowerName, lower) = layers[i - 1];
    final (upperName, upper) = layers[i];
    expect(
      _indexOf(lower),
      lessThan(_indexOf(upper)),
      reason: '$lowerName (${lower.value}) must be below $upperName (${upper.value})',
    );
  }
}

void main() {
  group('ZLayers', () {
    test('orders app context layers from workspace chrome up to third-party overlays', () {
      _expectStrictlyIncreasing(const [
        ('editorShell', ZLayers.editorShell),
        ('fileTree', ZLayers.fileTree),
        ('splitPanelHandle', ZLayers.splitPanelHandle),
        ('fileTreeDrawerBackdrop', ZLayers.fileTreeDrawerBackdrop),
        ('fileTreeDrawer', ZLayers.fileTreeDrawer),
        ('appBar', ZLayers.appBar),
        ('popover', ZLayers.popover),
        ('tooltip', ZLayers.tooltip),
        ('contextMenu', ZLayers.contextMenu),
        ('commandPalette', ZLayers.commandPalette),
        ('modal', ZLayers.modal),
        ('cookieNotification', ZLayers.cookieNotification),
      ]);
    });

    test('orders editor shell layers from editor chrome up to code actions', () {
      _expectStrictlyIncreasing(const [
        ('editorBreadcrumbs', ZLayers.editorBreadcrumbs),
        ('editorFloatingAction', ZLayers.editorFloatingAction),
        ('editorToast', ZLayers.editorToast),
        ('problemsLimitNotice', ZLayers.problemsLimitNotice),
        ('previewTaskStatus', ZLayers.previewTaskStatus),
        ('codeActions', ZLayers.codeActions),
      ]);
    });

    test('orders app bar internal layers', () {
      _expectStrictlyIncreasing(const [
        ('appBarSection', ZLayers.appBarSection),
        ('appBarRibbon', ZLayers.appBarRibbon),
      ]);
    });

    test('orders file tree internal layers above sticky folders', () {
      expect(ZLayers.fileTreeStickyFolderBase, greaterThan(0));
      expect(ZLayers.fileTreeStickyFolderBase, lessThan(_indexOf(ZLayers.fileTreeHeader)));
      _expectStrictlyIncreasing(const [
        ('fileTreeHeader', ZLayers.fileTreeHeader),
        ('fileTreeInput', ZLayers.fileTreeInput),
      ]);
      expect(_indexOf(ZLayers.fileTreeInputValidation), greaterThan(0));
    });

    test('places CodeMirror dialog close button above dialog content', () {
      expect(_indexOf(ZLayers.codeMirrorDialogClose), greaterThan(0));
    });
  });
}
