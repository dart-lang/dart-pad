// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:jaspr/dom.dart';
import 'package:jaspr_content/theme.dart';

import 'features/shared/z_layers.dart';

final colorPrimary = const ColorToken('primary', Color('#1B86F5'), dark: Color('#208FFD'));
final colorOnPrimary = const ColorToken('on-primary', Color('#FFFFFF'), dark: Color('#0C141D'));
final colorSurface = const ColorToken('surface', Color('#F5F5F7'), dark: Color('#1D2834'));
final colorOnSurface = const ColorToken('on-surface', Color('#000000'), dark: Color('#FFFFFF'));
final colorContainer = const ColorToken('container', Color('#FFFFFF'), dark: Color('#0C141D'));
final colorOnContainer = const ColorToken('on-container', Color('#000000'), dark: Color('#FFFFFF'));
final colorEditorBackground = const ColorToken('editor-background', Color('#FFFFFF'), dark: Color('#0E161F'));
final colorEditorLineNumber = const ColorToken('editor-line-number', Color('#D0D0D2'), dark: Color('#909090'));

/// The color mixed into [colorSurface] to produce [colorBorder].
///
/// Kept separate from [colorOnSurface] so borders keep their blue tint in the
/// light theme while text is black.
final colorBorderTint = const ColorToken('border-tint', Color('#445F91'), dark: Color('#FFFFFF'));
final colorBorder = colorSurface.highlight(colorBorderTint, 0.10);

/// The background of a button while the pointer is over it.
final colorButtonHover = colorSurface.highlight(colorOnSurface, 0.1);
const colorBackdrop = Color.rgba(0, 0, 0, 0.55);
const colorDartDarkBlue = Color('#01579B');
const colorDartLightBlue = Color('#40C4FF');

/// Shared outer height for the Explorer, Editor tab bar, and Preview pane headers.
const paneHeaderHeight = Unit.pixels(38);

/// Shared top corner radius for editor and bottom-panel tabs.
final tabTopBorderRadius = BorderRadius.only(topLeft: .circular(6.px), topRight: .circular(6.px));

extension ColorHighlight on Color {
  Color highlight(Color overlay, double amount) {
    return Color('color-mix(in hsl, $value, ${overlay.value} ${amount * 100}%)');
  }
}

final colorTabActive = ColorToken(
  'tab-active',
  colorEditorBackground,
  dark: colorEditorBackground,
);
final colorTabInactive = ColorToken(
  'tab-inactive',
  colorSurface,
  dark: colorSurface,
);

final colorError = const ColorToken('error', Color('#F44336'));
final colorErrorSurface = const ColorToken('error-surface', Color('#FFEBE9'), dark: Color('#351f1f'));
final colorWarning = const ColorToken('warning', Color('#FBC02C'), dark: Color('#FFEB3A'));
final colorInfo = const ColorToken('info', Color('#208FFD'));
final colorSuccess = const ColorToken('success', Color('#4CAF50'));

/// Global styles that establish the document-level application layout.
/// The default UI font family fallback chain used across the application.
const defaultFontFamily = FontFamily.list([
  FontFamily('Roboto'),
  FontFamily('Inter'),
  FontFamily('Segoe UI'),
  FontFamilies.sansSerif,
]);

/// Monospace font family fallback chain used for code, shortcuts, and prompts.
const monospaceFontFamily = FontFamily.list([
  FontFamily('Consolas'),
  FontFamilies.monospace,
]);

@css
List<StyleRule> get appStyles => [
  css('html[data-theme="dark"]').styles(
    raw: {'color-scheme': 'dark'},
  ),
  css('html[data-theme="light"]').styles(
    raw: {'color-scheme': 'light'},
  ),
  css('html, body, #app').styles(
    width: 100.percent,
    height: 100.percent,
    padding: .zero,
    margin: .zero,
    overflow: .hidden,
    color: colorOnSurface,
    fontFamily: defaultFontFamily,
    backgroundColor: colorSurface,
  ),
  css('#app').styles(
    boxSizing: .borderBox,
    raw: {
      'height': '100dvh',
      'padding-bottom': 'env(safe-area-inset-bottom, 0px)',
    },
  ),
  css('.glue-cookie-notification-bar').styles(
    zIndex: ZLayers.cookieNotification,
  ),
  css('.material-symbols-outlined').styles(
    display: .inlineBlock,
    width: 1.em,
    height: 1.em,
    overflow: .hidden,
    fontFamily: const FontFamily('Material Symbols Outlined'),
    fontWeight: FontWeight.normal,
    fontStyle: FontStyle.normal,
    letterSpacing: 0.px,
    lineHeight: 1.em,
    whiteSpace: .noWrap,
    raw: {
      'direction': 'ltr',
      'text-rendering': 'optimizeLegibility',
      'text-transform': 'none',
      'word-wrap': 'normal',
      '-webkit-font-feature-settings': "'liga'",
      'font-feature-settings': "'liga'",
      '-webkit-font-smoothing': 'antialiased',
      'font-variation-settings': "'FILL' 1, 'wght' 400, 'GRAD' 0, 'opsz' 24",
    },
  ),
  ...[
    colorPrimary,
    colorOnPrimary,
    colorSurface,
    colorOnSurface,
    colorContainer,
    colorOnContainer,
    colorEditorBackground,
    colorEditorLineNumber,
    colorBorderTint,
    colorTabActive,
    colorTabInactive,
    colorError,
    colorErrorSurface,
    colorWarning,
    colorInfo,
    colorSuccess,
  ].build(),
];
