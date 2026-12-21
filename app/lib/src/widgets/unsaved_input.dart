import 'dart:convert';

import 'package:flutter/material.dart';

import '../l10n.dart';

/// The question before a page with unsaved input closes.
typedef LeaveQuestion = ({
  String title,
  String body,
  String leave,
  String keep,
});

/// A page that would lose what was entered on it if it closed. A tapped
/// notification and the section's own tab close the pages above a section's
/// start page; they ask first when [unsavedInput] finds one with input that
/// is stored nowhere (#658).
mixin UnsavedInput<T extends StatefulWidget> on State<T> {
  static final _pages = <UnsavedInput>{};

  /// Everything entered here, compared with how the page opened. Text
  /// fields, sets, dates, enums and anything with `toJson` may stand in it
  /// as they are. Null when there is nothing (more) to lose.
  Object? get input;

  /// Opened with something that is stored nowhere yet: a photo just taken,
  /// text from the quick entry, a recipe being imported.
  bool get prefilled => false;

  /// Asks something else than "discard the input?".
  LeaveQuestion? get leaveQuestion => null;

  String? _opened;
  ModalRoute<Object?>? _route;
  NavigatorState? _navigator;

  /// The route it is on; null once that is closed, also while it still
  /// moves out.
  ModalRoute<Object?>? get openRoute =>
      mounted && (_route?.isActive ?? false) ? _route : null;

  bool get _unsaved =>
      prefilled ||
      (_opened != null && input != null && _opened != _frozen(input));

  @override
  void initState() {
    super.initState();
    _pages.add(this);
    // As it opened, once the page has set itself up and before anybody
    // could type.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _opened = _frozen(input);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
    _navigator = Navigator.maybeOf(context);
  }

  @override
  void dispose() {
    _pages.remove(this);
    super.dispose();
  }

  static String _frozen(Object? input) =>
      jsonEncode(input, toEncodable: _plain);

  static Object? _plain(Object? value) => switch (value) {
    TextEditingController(:final text) => text,
    Set() => value.toList()..sort(),
    DateTime() => value.toIso8601String(),
    Enum() => value.name,
    _ => (value as dynamic).toJson(),
  };
}

/// The open pages of [navigator] that take input, the topmost last.
Iterable<UnsavedInput> openInputPages(NavigatorState navigator) =>
    UnsavedInput._pages.where(
      (page) => page.openRoute != null && identical(page._navigator, navigator),
    );

/// The page of [navigator] whose input would be lost if it went back to
/// its start page (which itself stays), leaving out routes that [stays]
/// keeps; null when nothing is.
UnsavedInput? unsavedInput(
  NavigatorState navigator, {
  bool Function(Route<Object?> route)? stays,
}) => openInputPages(navigator)
    .where(
      (page) =>
          !page.openRoute!.isFirst &&
          !(stays?.call(page.openRoute!) ?? false) &&
          page._unsaved,
    )
    .lastOrNull;

/// One question per page stack: notifications tapped while it is open wait
/// for the same answer.
final _asking = <NavigatorState, Future<bool>>{};

/// Whether the pages above the start page of [navigator] may close: yes
/// without unsaved input, else as the person decides. [place] names the
/// section they belong to, which may not be the one on screen.
Future<bool> mayCloseInput(
  BuildContext context,
  NavigatorState navigator, {
  required String place,
  bool Function(Route<Object?> route)? stays,
}) async {
  final page = unsavedInput(navigator, stays: stays);
  if (page == null) return true;
  final question =
      page.leaveQuestion ??
      (
        title: tr.unsavedInputTitle,
        body: tr.unsavedInputBody(place),
        leave: tr.unsavedInputDiscard,
        keep: tr.unsavedInputKeep,
      );
  return _asking[navigator] ??=
      showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(question.title),
          content: Text(question.body),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(question.leave),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(question.keep),
            ),
          ],
        ),
      ).then((leave) => leave ?? false).whenComplete(() {
        _asking.remove(navigator);
      });
}
