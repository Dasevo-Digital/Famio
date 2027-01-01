import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../data/phone_calendars.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../environment.dart';
import '../format.dart';
import '../l10n.dart';
import '../location/location_sharing.dart';
import '../platform/device_calendar.dart';
import 'section_header.dart';

/// "Handy" on a phone, "Gerät" on a tablet, also in split view.
String phoneCalendarsTitle(BuildContext context) {
  final display = View.of(context).display;
  final size = display.size / display.devicePixelRatio;
  return size.shortestSide >= 600
      ? tr.phoneCalendarsTitleDevice
      : tr.phoneCalendarsTitlePhone;
}

/// What to say about chosen calendars this device does not have; null when
/// all are there.
String? phoneCalendarsLost(PhoneCalendars calendars) =>
    calendars.missing.isNotEmpty
    ? tr.phoneCalendarsMissing(calendars.missing.join(', '))
    : calendars.unknown
    ? tr.phoneCalendarsUnknown
    : null;

/// The device's calendars as busy times for the family (#691), or without
/// a server as read-only appointments on this device.
class PhoneCalendarsSection extends StatefulWidget {
  const PhoneCalendarsSection({super.key});

  @override
  State<PhoneCalendarsSection> createState() => _PhoneCalendarsSectionState();
}

class _PhoneCalendarsSectionState extends State<PhoneCalendarsSection> {
  /// While the system asks or the list is read.
  var _busy = false;

  PhoneCalendars get _calendars => AppScope.read(context).phoneCalendars;

  Future<void> _choose() async {
    final calendars = _calendars;
    final local = AppScope.read(context).localMode;
    setState(() => _busy = true);
    List<PhoneCalendar>? found;
    var allowed = false;
    try {
      allowed =
          await DeviceCalendar.granted() || await DeviceCalendar.request();
      if (allowed) found = await DeviceCalendar.calendars();
    } on PlatformException {
      // Told below.
    } on MissingPluginException {
      // Likewise.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!allowed) return _showRefused();
    if (found == null) {
      _say(tr.phoneCalendarsUnreadable);
      return;
    }
    final chosen = await showDialog<Set<String>>(
      context: context,
      builder: (context) => _ChooseDialog(
        calendars: [
          for (final c in found!)
            // Famio knows the family's birthdays itself, and they keep
            // nobody busy.
            if (local || !c.birthdays) c,
        ],
        chosen: calendars.chosen,
        local: local,
      ),
    );
    if (chosen == null || !mounted) return;
    if (chosen.isEmpty) {
      if (calendars.on) await _turnOff();
      return;
    }
    await calendars.choose(chosen);
  }

  Future<void> _turnOff() async {
    final local = AppScope.read(context).localMode;
    await _calendars.turnOff();
    if (mounted && !local) _say(tr.phoneCalendarsIsOff);
  }

  Future<void> _refresh() async {
    final calendars = _calendars;
    await calendars.refresh(force: true);
    if (!mounted) return;
    if (calendars.failed) _say(tr.phoneCalendarsUnreadable);
  }

  /// Never asked on this phone (its data came from another's backup), the
  /// system asks now. Else only its settings help.
  Future<void> _allow() async {
    final calendars = _calendars;
    setState(() => _busy = true);
    var allowed = false;
    try {
      allowed = await DeviceCalendar.request();
    } on PlatformException {
      // Not allowed then.
    } on MissingPluginException {
      // Likewise.
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (!allowed) return _showRefused();
    await calendars.refresh(force: true);
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _showRefused() => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(tr.phoneCalendarsRefusedTitle),
      content: Text(_refusedText),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonClose),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(context);
            LocationSharing.openAppSettings();
          },
          child: Text(tr.commonOpenSettings),
        ),
      ],
    ),
  );

  /// iOS knows "add only" and "full access", nothing for reading alone.
  static String get _refusedText => AppEnv.onIos
      ? '${tr.phoneCalendarsRefusedText} ${tr.phoneCalendarsFullAccess}'
      : tr.phoneCalendarsRefusedText;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final calendars = state.phoneCalendars;
    final local = state.localMode;
    return ListenableBuilder(
      listenable: calendars,
      builder: (context, _) {
        final theme = Theme.of(context);
        final readAt = calendars.readAt;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SectionHeader(
              phoneCalendarsTitle(context),
              local
                  ? tr.phoneCalendarsLocalSubtitle
                  : tr.phoneCalendarsSubtitle,
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                local
                    ? tr.phoneCalendarsLocalWhat
                    : tr.phoneCalendarsWhatIsSent,
                style: theme.textTheme.bodySmall,
              ),
            ),
            if (calendars.on)
              ListTile(
                leading: const Icon(AppIcons.smartphone),
                title: Text(tr.phoneCalendarsChosen(calendars.chosen.length)),
                subtitle: Text(
                  readAt == null
                      ? tr.phoneCalendarsNotYet
                      : tr.phoneCalendarsUpdated(dateTimeLabel(readAt)),
                ),
              ),
            if (calendars.refused)
              _Notice(_refusedText, onAllow: _busy ? null : _allow)
            else if (phoneCalendarsLost(calendars) case final text?)
              _Notice(text),
            if (calendars.serverTooOld) _Notice(tr.phoneCalendarsServerTooOld),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  FilledButton.tonalIcon(
                    icon: const Icon(AppIcons.calendarCheck),
                    label: Text(
                      calendars.on
                          ? tr.phoneCalendarsChange
                          : tr.phoneCalendarsChoose,
                    ),
                    onPressed: _busy ? null : _choose,
                  ),
                  if (calendars.on) ...[
                    TextButton(
                      onPressed: calendars.reading ? null : _refresh,
                      child: Text(tr.phoneCalendarsRefresh),
                    ),
                    TextButton(
                      onPressed: _turnOff,
                      child: Text(tr.commonTurnOff),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Something the owner should know about, and may do something about.
class _Notice extends StatelessWidget {
  const _Notice(this.text, {this.onAllow});

  final String text;
  final VoidCallback? onAllow;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final ground = c.tint(FamioSection.home);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: SoftCard(
        color: ground,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(text, style: Theme.of(context).textTheme.bodyMedium),
            if (onAllow != null)
              TextButton(
                onPressed: onAllow,
                style: TextButton.styleFrom(
                  foregroundColor: c.sectionText(
                    FamioSection.calendar,
                    on: ground,
                  ),
                ),
                child: Text(tr.phoneCalendarsAllow),
              ),
          ],
        ),
      ),
    );
  }
}

class _ChooseDialog extends StatefulWidget {
  const _ChooseDialog({
    required this.calendars,
    required this.chosen,
    required this.local,
  });

  final List<PhoneCalendar> calendars;
  final Set<String> chosen;
  final bool local;

  @override
  State<_ChooseDialog> createState() => _ChooseDialogState();
}

class _ChooseDialogState extends State<_ChooseDialog> {
  late final _chosen = {
    for (final c in widget.calendars)
      if (widget.chosen.contains(c.id) && !c.fromFamio) c.id,
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final byAccount = <String, List<PhoneCalendar>>{};
    for (final c in widget.calendars) {
      (byAccount[c.account] ??= []).add(c);
    }
    return AlertDialog(
      scrollable: true,
      title: Text(tr.phoneCalendarsChoose),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.calendars.isEmpty)
            Text(tr.phoneCalendarsNone)
          else
            Text(
              widget.local
                  ? tr.phoneCalendarsLocalWhat
                  : tr.phoneCalendarsPickHint,
              style: theme.textTheme.bodySmall,
            ),
          for (final MapEntry(key: account, value: calendars)
              in byAccount.entries) ...[
            if (account.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(account, style: theme.textTheme.labelLarge),
              ),
            for (final c in calendars)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(c.name),
                subtitle: c.fromFamio ? Text(tr.phoneCalendarsFromFamio) : null,
                value: _chosen.contains(c.id),
                onChanged: c.fromFamio
                    ? null
                    : (on) => setState(
                        () => on ? _chosen.add(c.id) : _chosen.remove(c.id),
                      ),
              ),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonCancel),
        ),
        if (widget.calendars.isNotEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(context, _chosen),
            child: Text(tr.commonApply),
          ),
      ],
    );
  }
}
