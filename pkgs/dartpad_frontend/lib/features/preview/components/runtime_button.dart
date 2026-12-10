// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';

import '../../../app_styles.dart';
import '../../shared/components/tooltip.dart';
import '../../shared/icons.dart';
import '../view_models/preview_view_model.dart';

/// A button component used to trigger preview runtime actions
/// (Run, Restart, Reload, Stop).
final class RuntimeButton extends StatelessComponent {
  /// Creates a runtime button with direct configurations.
  const RuntimeButton({
    required this.title,
    required this.icon,
    required this.isEnabled,
    required this.onClick,
    this.tooltip,
    this.iconClass,
    super.key,
  });

  /// Runs the explicitly selected project entrypoint.
  factory RuntimeButton.run({
    required PreviewViewModel previewViewModel,
  }) {
    final entrypoint = previewViewModel.entrypoint;
    return RuntimeButton(
      title: 'Run',
      icon: 'play_arrow',
      isEnabled: previewViewModel.canStart,
      onClick: previewViewModel.runCurrent,
      tooltip: entrypoint == null ? null : 'Run $entrypoint',
      iconClass: 'runtime-button-icon-run',
    );
  }

  /// Factory constructor for a 'Restart' button that recompiles and restarts
  /// execution of the currently running entrypoint.
  factory RuntimeButton.restart({required PreviewViewModel previewViewModel}) {
    final entrypoint = previewViewModel.entrypoint;
    return RuntimeButton(
      title: 'Restart',
      icon: 'restart_alt',
      isEnabled: previewViewModel.canRestart,
      onClick: previewViewModel.restartCode,
      tooltip: 'Restart preview${entrypoint == null ? '' : ' from $entrypoint'}',
    );
  }

  /// Factory constructor for a 'Reload' button that hot reloads changes
  /// in the currently running entrypoint.
  factory RuntimeButton.reload({required PreviewViewModel previewViewModel}) {
    final entrypoint = previewViewModel.entrypoint;
    return RuntimeButton(
      title: 'Reload',
      icon: 'bolt',
      isEnabled: previewViewModel.canHotReload,
      onClick: () => previewViewModel.hotReloadCode(),
      tooltip: 'Reload preview${entrypoint == null ? '' : ' from $entrypoint'}',
      iconClass: 'runtime-button-icon-reload',
    );
  }

  /// Factory constructor for a 'Stop' button that terminates execution
  /// and stops the running application preview.
  factory RuntimeButton.stop({required PreviewViewModel previewViewModel}) {
    return RuntimeButton(
      title: 'Stop',
      icon: 'stop',
      isEnabled: previewViewModel.canStop,
      onClick: () => previewViewModel.stopCode(),
      tooltip: 'Stop preview',
      iconClass: 'runtime-button-icon-stop',
    );
  }

  /// The button label, also used as tooltip when [tooltip] is null.
  final String title;

  /// The name of the icon to render within the button.
  final String icon;

  /// Whether the button is enabled for interaction.
  final bool isEnabled;

  /// Callback executed when the button is clicked.
  final Future<void> Function() onClick;

  /// The tooltip to display on hover. Defaults to [title] when null.
  final String? tooltip;

  /// Optional CSS class applied to the icon for semantic coloring.
  final String? iconClass;

  @override
  Component build(BuildContext context) {
    return Tooltip(
      message: tooltip ?? title,
      child: button(
        classes: 'runtime-button',
        disabled: !isEnabled,
        attributes: {
          'aria-label': title,
        },
        onClick: isEnabled ? () => unawaited(onClick()) : null,
        [
          Icon(
            icon,
            size: 18.0,
            classes: ['runtime-button-icon', ?iconClass].join(' '),
          ),
          span(classes: 'runtime-button-label', [.text(title)]),
        ],
      ),
    );
  }

  @css
  static List<StyleRule> get styles => [
    css('.runtime-button', [
      css('&').styles(
        display: .flex,
        position: const .relative(),
        width: 24.px,
        height: 24.px,
        padding: .zero,
        border: .none,
        radius: .circular(4.px),
        cursor: .pointer,
        transition: Transition('background-color', duration: 150.ms, curve: .ease),
        justifyContent: .center,
        alignItems: .center,
        color: colorOnSurface,
        whiteSpace: .noWrap,
        backgroundColor: Colors.transparent,
      ),
      css('& > *').styles(
        raw: {'flex-shrink': '0'},
      ),
      css('&:not(:disabled):hover').styles(
        backgroundColor: colorButtonHover,
      ),
      css('&:disabled').styles(
        cursor: .notAllowed,
      ),
      css('&:disabled > *').styles(
        opacity: 0.5,
      ),
      css('.runtime-button-icon-run').styles(
        color: colorSuccess,
      ),
      css('.runtime-button-icon-reload').styles(
        color: const Color('#E5A50A'),
      ),
      css('.runtime-button-icon-stop').styles(
        color: const Color('#D32F2F'),
      ),
      css('.runtime-button-label').styles(
        display: .none,
        color: colorOnSurface,
        fontSize: 13.px,
        fontWeight: .w500,
        whiteSpace: .noWrap,
      ),
    ]),
  ];
}
