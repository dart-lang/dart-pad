// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'dart:async';

import 'package:jaspr/dom.dart';
import 'package:jaspr/jaspr.dart';
import 'package:web/web.dart' as web;

import '../../../app_styles.dart';
import '../../../sdks.g.dart';
import '../icons.dart';
import '../links.dart';
import '../sdk_info.dart';
import '../sdk_kind.dart';
import '../task_status.dart';
import 'dropdown_menu.dart';
import 'icon_button.dart';
import 'sdk_tag.dart';
import 'task_status_indicator.dart';
import 'tooltip.dart';

/// The application footer with links, runtime information, and shortcuts.
final class Footer extends StatefulComponent {
  /// Creates the application footer.
  const Footer({
    required this.taskStatus,
    this.statusMessage,
    this.isSmallScreen = false,
    this.currentSdk,
    this.onSelectSdk,
    required this.onOpenShortcuts,
    super.key,
  });

  /// Recent application task activity.
  final TaskStatusController taskStatus;

  /// An optional editor error or warning shown alongside task activity.
  final String? statusMessage;

  /// Whether the footer is rendered in a small-screen layout.
  final bool isSmallScreen;

  /// The currently active SDK.
  final SdkInfo? currentSdk;

  /// Callback when a different SDK is selected.
  final ValueChanged<SdkInfo>? onSelectSdk;

  /// Callback when the keyboard shortcuts dialog should be opened.
  final VoidCallback onOpenShortcuts;

  @override
  State<Footer> createState() => _FooterState();

  @css
  static List<StyleRule> get styles => _FooterState.styles;
}

// Reduced keeps the SDK details but omits links; compact also shortens labels.
enum _FooterLayout { full, reduced, compact }

class _FooterState extends State<Footer> {
  late bool _isCompact;
  late final StreamSubscription<web.Event> _resizeSubscription;

  @override
  void initState() {
    super.initState();
    _isCompact = web.window.innerWidth < 500;
    _resizeSubscription = web.EventStreamProviders.resizeEvent.forTarget(web.window).listen((_) {
      final isCompact = web.window.innerWidth < 500;
      if (isCompact != _isCompact) {
        setState(() => _isCompact = isCompact);
      }
    });
  }

  @override
  void dispose() {
    _resizeSubscription.cancel();
    super.dispose();
  }

  @override
  Component build(BuildContext context) {
    // The compact breakpoint is independent of the workspace's small-screen layout.
    final layout = switch ((_isCompact, component.isSmallScreen)) {
      (true, _) => _FooterLayout.compact,
      (false, true) => _FooterLayout.reduced,
      (false, false) => _FooterLayout.full,
    };
    return _buildFooter(layout);
  }

  Component _buildFooter(_FooterLayout layout) {
    final compact = layout == _FooterLayout.compact;
    return footer(classes: 'app-footer', [
      div(classes: 'app-footer-buttons', [
        IconButton(
          icon: 'keyboard',
          label: 'Keyboard shortcuts',
          tooltip: 'Keyboard shortcuts',
          onClick: (_) => component.onOpenShortcuts(),
        ),
        if (layout == _FooterLayout.full) ...[
          _buildPrivacyNoticeLink(),
          _buildFeedbackLink(),
        ],
      ]),
      if (component.statusMessage case final message?)
        div(classes: 'app-footer-message', [.text(message)])
      else
        const div(classes: 'app-footer-spacer', []),
      TaskStatusIndicator(controller: component.taskStatus),
      _buildSdkSelector(compact: compact),
    ]);
  }

  Component _buildSdkSelector({required bool compact}) {
    final currentSdk = component.currentSdk;
    final onSelectSdk = component.onSelectSdk;
    final label = currentSdk?.displayName ?? 'Dart …';

    return DropdownMenu.columns(
      openUp: true,
      disabled: onSelectSdk == null,
      trigger: Tooltip(
        message: 'Select DartPad SDK',
        child: button(
          // A fixed width keeps the footer from shifting when switching between Dart and Flutter.
          classes: compact ? 'app-footer-sdk-trigger' : 'app-footer-sdk-trigger app-footer-sdk-trigger-fixed',
          disabled: onSelectSdk == null,
          attributes: {'aria-label': 'Select DartPad SDK ($label)'},
          [
            span(classes: 'app-footer-sdk-label', _buildSdkLabel(currentSdk, compact: compact)),
          ],
        ),
      ),
      columns: _sdkColumns(),
    );
  }

  /// The trigger label, with the Flutter and Dart logos standing in for their names.
  List<Component> _buildSdkLabel(SdkInfo? sdk, {required bool compact}) {
    if (sdk == null) {
      return const [SdkLogo(.dart), .text('…')];
    }
    if (compact) {
      return [SdkLogo(sdk.kind)];
    }
    final channel = sdk.channel;
    return [
      if (sdk.shortFlutterVersion case final flutter?) ...[
        const SdkLogo(.flutter),
        .text('$flutter •'),
      ],
      const SdkLogo(.dart),
      .text(sdk.shortDartVersion),
      if (channel != null) SdkTag(channel),
    ];
  }

  /// The popup's contents: one column per SDK kind, each listing its available SDKs.
  ///
  /// Kept apart from the popup itself so that supporting more SDKs (e.g. a
  /// scrollable list with sticky headers) only needs changes here.
  List<List<DropdownMenuEntry>> _sdkColumns() {
    final currentSdk = component.currentSdk;
    final onSelectSdk = component.onSelectSdk;
    return [
      for (final kind in const [SdkKind.flutter, SdkKind.dart])
        [
          DropdownMenuDivider(label: kind.label, leading: SdkLogo(kind)),
          // `availableSdks` is ordered oldest to newest; the menu lists the newest first.
          for (final sdk in availableSdks.where((sdk) => sdk.kind == kind).toList().reversed)
            DropdownMenuItem(
              label: sdk.menuLabel,
              trailing: sdk.channel == null ? null : SdkTag(sdk.channel!),
              isSelected: sdk == currentSdk,
              onPressed: () => onSelectSdk?.call(sdk),
            ),
        ],
    ];
  }

  Component _buildPrivacyNoticeLink() {
    return const a(
      href: privacyNoticeUrl,
      target: Target.blank,
      classes: 'app-footer-link',
      attributes: {'rel': 'noopener noreferrer'},
      [
        .text('Privacy notice'),
        Icon('open_in_new', size: 14),
      ],
    );
  }

  Component _buildFeedbackLink() {
    return const a(
      href: feedbackUrl,
      target: Target.blank,
      classes: 'app-footer-link',
      attributes: {'rel': 'noopener noreferrer'},
      [
        .text('Feedback'),
        Icon('open_in_new', size: 14),
      ],
    );
  }

  static List<StyleRule> get styles => [
    ...TaskStatusIndicator.styles,
    ...SdkLogo.styles,
    ...SdkTag.styles,
    css('.app-footer').styles(
      display: .flex,
      minHeight: 34.px,
      padding: .symmetric(horizontal: 10.px),
      border: .only(
        top: .solid(color: colorBorder, width: 2.px),
      ),
      alignItems: .center,
      gap: Gap.all(10.px),
      flex: const .shrink(0),
      color: colorOnSurface,
      fontSize: 11.px,
      backgroundColor: colorSurface,
    ),
    css('.app-footer-buttons').styles(
      display: .flex,
      minWidth: .zero,
      alignItems: .center,
      gap: Gap.all(10.px),
    ),
    css('.app-footer .material-symbols-outlined').styles(
      display: .block,
      lineHeight: 1.em,
    ),
    css('.app-footer-link').styles(
      display: .inlineFlex,
      padding: .symmetric(horizontal: 8.px),
      alignItems: .center,
      gap: Gap.all(4.px),
      color: colorOnSurface,
      textDecoration: .none,
      whiteSpace: .noWrap,
    ),
    css('.app-footer-link:hover').styles(color: colorOnSurface),
    css('.app-footer-sdk-trigger').styles(
      display: .inlineFlex,
      position: const .relative(),
      height: 28.px,
      padding: .symmetric(horizontal: 6.px),
      border: .none,
      radius: .circular(4.px),
      outline: const Outline(style: .none),
      transition: Transition('background-color', duration: 150.ms, curve: .ease),
      alignItems: .center,
      gap: Gap.all(4.px),
      flex: const .shrink(0),
      color: colorOnSurface,
      fontFamily: const .list([FontFamilies.sansSerif]),
      fontSize: 11.px,
      textOverflow: .ellipsis,
      whiteSpace: .noWrap,
      backgroundColor: Colors.transparent,
    ),
    css('.app-footer-sdk-trigger').styles(cursor: .pointer),
    css('.app-footer-sdk-trigger:not(:disabled):hover, .app-footer-sdk-trigger:not(:disabled):focus').styles(
      backgroundColor: colorButtonHover,
    ),
    css('.app-footer-sdk-trigger:disabled').styles(
      opacity: 0.7,
      cursor: .notAllowed,
    ),
    // Wide enough for the longest label (Flutter version, Dart version and channel tag).
    css('.app-footer-sdk-trigger-fixed').styles(
      width: 176.px,
      boxSizing: .borderBox,
      justifyContent: .end,
    ),
    css('.app-footer-sdk-label').styles(
      display: .inlineFlex,
      alignItems: .center,
      gap: Gap.all(4.px),
    ),
    // Allow SDK labels to wrap on small screens.
    css('.app-footer .dropdown-menu-columns ul').styles(
      minWidth: .zero,
      maxWidth: 100.percent,
    ),
    css('.app-footer .dropdown-menu-item-name').styles(
      minWidth: .zero,
      whiteSpace: .normal,
      raw: {'overflow-wrap': 'anywhere'},
    ),
    css('.app-footer-spacer').styles(flex: const .grow(1)),
    css('.app-footer .task-status-trigger').styles(
      width: 100.percent,
      minWidth: .zero,
      boxSizing: .borderBox,
    ),
    css('.app-footer-message').styles(
      minWidth: .zero,
      margin: const Margin.only(left: Unit.auto),
      overflow: .hidden,
      textAlign: .right,
      fontSize: 11.px,
      textOverflow: .ellipsis,
      whiteSpace: .noWrap,
    ),
  ];
}
