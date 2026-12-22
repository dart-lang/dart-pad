// Copyright (c) 2026, the Dart project authors.  Please see the AUTHORS file
// for details. All rights reserved. Use of this source code is governed by a
// BSD-style license that can be found in the LICENSE file.

/// DOM queries that select elements without relying on styling classes.
///
/// Prefer [byRole] with an accessible name for buttons, menu items, and other
/// controls. Use [byTestId] for elements that have no unique role and name,
/// such as layout containers, icons, or hidden inputs.
///
/// All queries search inside `within`, or the whole document by default. They
/// fail when more than one element matches instead of silently picking the
/// first one, and also match elements that are currently hidden.
library;

import 'package:web/web.dart' as web;

/// Returns the only element with ARIA [role] and, if given, the accessible
/// [name].
///
/// The accessible name is simplified to the `aria-label`, or else the text
/// content.
T byRole<T extends web.Element>(String role, {String? name, web.Element? within}) =>
    byRoleOrNull<T>(role, name: name, within: within) ??
    (throw StateError('Found no element with ${_describeRole(role, name)}.'));

/// Like [byRole], but returns `null` when nothing matches.
T? byRoleOrNull<T extends web.Element>(String role, {String? name, web.Element? within}) {
  // Buttons are the only elements that tests look up by an implicit role.
  final selector = role == 'button' ? 'button:not([role]), [role="button"]' : '[role="$role"]';
  final matches = _query(selector, within).where((element) => name == null || _accessibleName(element) == name);
  return _atMostOne(matches, _describeRole(role, name)) as T?;
}

/// The CSS selector for elements carrying `data-testid="[id]"`.
///
/// [id] is inserted unescaped, so it must not contain quotes or backslashes.
String testIdSelector(String id) => '[data-testid="$id"]';

/// Returns the only element with test [id].
T byTestId<T extends web.Element>(String id, {web.Element? within}) =>
    byTestIdOrNull<T>(id, within: within) ?? (throw StateError('Found no element with test id "$id".'));

/// Like [byTestId], but returns `null` when nothing matches.
T? byTestIdOrNull<T extends web.Element>(String id, {web.Element? within}) =>
    _atMostOne(_query(testIdSelector(id), within), 'test id "$id"') as T?;

String _describeRole(String role, String? name) => 'role "$role"${name == null ? '' : ' and name "$name"'}';

String? _accessibleName(web.Element element) => element.getAttribute('aria-label') ?? element.textContent?.trim();

List<web.Element> _query(String selector, web.Element? within) {
  final nodes = within?.querySelectorAll(selector) ?? web.document.querySelectorAll(selector);
  return [for (var i = 0; i < nodes.length; i++) nodes.item(i)! as web.Element];
}

web.Element? _atMostOne(Iterable<web.Element> matches, String description) {
  if (matches.length > 1) {
    throw StateError('Expected one element with $description, found ${matches.length}.');
  }
  return matches.firstOrNull;
}
