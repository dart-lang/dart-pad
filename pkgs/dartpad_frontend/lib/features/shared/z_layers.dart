// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

import 'package:jaspr/dom.dart';

/// Every z-index used by the app, as named stacking layers.
///
/// A positioned element or flex item with a z-index creates a stacking
/// context, and z-index values are only compared between siblings within the
/// same context. The layers are therefore grouped by the context they are used
/// in. A layer in the editor shell context can never paint above a layer in
/// the app context, whatever its value, because the whole editor shell paints
/// at [editorShell]. Note that `container-type` does not create a context.
///
/// Each context has its own small scale, ordered by how an element appears:
/// persistent content and chrome below transient popovers and menus, those
/// below tooltips, and everything below modals. Each group below owns a range
/// of values with gaps.
///
/// The `avoid_raw_z_index` lint from `pkgs/dartpad_lints` catches direct
/// `ZIndex` constructions and plain numeric raw values defined elsewhere.
abstract final class ZLayers {
  // ===========================================================================
  // App context: descendants of the app shell, compared document-wide.
  // ===========================================================================

  // --- Workspace (0–99): the file tree, editor shell, and their split. ------

  /// The editor shell, which contains every layer of the editor shell context.
  static const editorShell = ZIndex(0);

  /// The file tree panel, above the editor shell so that its menus and
  /// tooltips can extend over the editor.
  static const fileTree = ZIndex(10);

  /// Drag handles between split panels, above the panels on both sides.
  static const splitPanelHandle = ZIndex(20);

  /// The backdrop behind the file tree drawer in the small layout.
  static const fileTreeDrawerBackdrop = ZIndex(30);

  /// The file tree drawer in the small layout, above its backdrop.
  static const fileTreeDrawer = ZIndex(40);

  // --- Chrome and transient UI (100–499). -----------------------------------

  /// The app bar, above the workspace so its menus open over it.
  static const appBar = ZIndex(100);

  /// Dropdown menus and popovers, above the chrome they open from.
  ///
  /// Dropdowns paint inside the context of the component that hosts them,
  /// such as the app bar, so this value only orders them within that context.
  static const popover = ZIndex(200);

  /// The app-wide context menu, above popovers.
  static const contextMenu = ZIndex(300);

  /// Tooltips of icon buttons, above the menus and popovers they describe.
  ///
  /// Tooltips paint inside the context of their button, and so stay below a
  /// modal that covers the button.
  static const tooltip = ZIndex(400);

  // --- Modal UI (500–999). --------------------------------------------------

  /// Modal dialogs and their backdrops, above all non-modal content.
  static const modal = ZIndex(500);

  /// The command palette, above modals it may be opened from.
  static const commandPalette = ZIndex(600);

  // --- Third party (1000+). -------------------------------------------------

  /// The third-party cookie notification bar, above all app content.
  static const cookieNotification = ZIndex(1000);

  // ===========================================================================
  // Editor shell context: descendants of the editor shell, which holds the
  // editor, the bottom panel, and the preview.
  //
  // CodeMirror's base theme sets panels such as rename to 300 and tooltips
  // such as hover, lint, and autocomplete to 500 in this context. Its gutters
  // (200) stay inside the scroller's own context.
  // ===========================================================================

  // --- Editor chrome (10–49): below CodeMirror, so autocomplete opens over it.

  /// Breadcrumbs that overlay the top of the editor.
  static const editorBreadcrumbs = ZIndex(10);

  /// Floating editor actions such as Run or the Markdown view switch.
  static const editorFloatingAction = ZIndex(20);

  /// Error toasts shown over the editor.
  static const editorToast = ZIndex(30);

  // --- Bottom panel and preview (50–99): below CodeMirror tooltips. ---------

  /// The notice when the problems panel limits its diagnostics, above the list.
  static const problemsLimitNotice = ZIndex(50);

  /// The task status overlay that covers the preview while it starts or fails.
  static const previewTaskStatus = ZIndex(60);

  // --- Above CodeMirror (600+). ---------------------------------------------

  /// The z-index of CodeMirror tooltips, the highest CodeMirror layer.
  static const _codeMirrorTooltips = 500;

  /// The code actions menu, above every CodeMirror overlay it is opened from.
  static const codeActions = ZIndex(_codeMirrorTooltips + 100);

  // ===========================================================================
  // Component contexts: stacking inside a single component's own context.
  // ===========================================================================

  // --- App bar: inside the app bar's context (see `appBar`). ---------------

  /// The left and right sections of the app bar.
  static const appBarSection = ZIndex(1);

  /// The preview ribbon, above the app bar sections it overlaps.
  static const appBarRibbon = ZIndex(2);

  // --- File tree: inside the file tree's context (see `fileTree`). ---------

  /// The base of sticky folders.
  ///
  /// Each folder paints at this value minus its depth, so that parent folders
  /// stay above the sticky children scrolling beneath them. It therefore also
  /// caps the nesting depth that stacks correctly.
  static const fileTreeStickyFolderBase = 100;

  /// The file tree header, above all sticky folders.
  static const fileTreeHeader = ZIndex(fileTreeStickyFolderBase + 10);

  /// The inline create and rename input, above all sticky folders and the header.
  static const fileTreeInput = ZIndex(fileTreeStickyFolderBase + 20);

  /// The validation message below the input, inside the input's own context.
  static const fileTreeInputValidation = ZIndex(1);

  // --- CodeMirror panels: inside CodeMirror's panel context. ---------------

  /// The close button of CodeMirror dialogs, above the dialog content.
  static const codeMirrorDialogClose = ZIndex(1);
}
