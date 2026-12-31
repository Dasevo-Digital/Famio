import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// One of the calendars on this device.
class PhoneCalendar {
  const PhoneCalendar({
    required this.id,
    required this.name,
    this.account = '',
    this.birthdays = false,
  });

  final String id;
  final String name;

  /// The account it belongs to, e.g. "iCloud" or a mail address.
  final String account;

  /// iOS makes this one from the contacts.
  final bool birthdays;

  /// Whether Famio itself fills it (a calendar link, the CalDAV account of
  /// a member): every appointment would show twice.
  bool get fromFamio => '$name $account'.toLowerCase().contains('famio');
}

/// The calendars of this phone or tablet (#691), read only: `AppDelegate`
/// on iPhone and iPad, `DeviceCalendar.kt` on Android. Elsewhere there are
/// none.
///
/// Throws a [PlatformException] with the code `denied` when Famio may not
/// read them, `unreadable` when that failed.
abstract final class DeviceCalendar {
  static const _channel = MethodChannel('famio/device_calendar');

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static final _changed = StreamController<void>.broadcast();

  /// Something in the device's calendars changed (while Famio runs, once
  /// they were read). Several signals may come for one change.
  static Stream<void> get changes {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'changed') _changed.add(null);
    });
    return _changed.stream;
  }

  /// Whether Famio may read them, without asking.
  static Future<bool> granted() async =>
      await _channel.invokeMethod<bool>('granted') ?? false;

  /// Asks for it; refused before, the system says no without asking.
  static Future<bool> request() async =>
      await _channel.invokeMethod<bool>('request') ?? false;

  static Future<List<PhoneCalendar>> calendars() async => [
    for (final c in await _list('calendars'))
      if (c['id'] case final String id)
        PhoneCalendar(
          id: id,
          name: c['name'] as String? ?? '',
          account: c['account'] as String? ?? '',
          birthdays: c['birthdays'] as bool? ?? false,
        ),
  ];

  /// When the owner is busy by [calendars] between [from] and [to]: nothing
  /// but times leaves the native side.
  static Future<({List<BusyBlock> blocks, List<BusyDays> days})> busy(
    Iterable<String> calendars,
    DateTime from,
    DateTime to,
  ) async {
    final blocks = <BusyBlock>[];
    final days = <BusyDays>[];
    for (final entry in await _times('busy', calendars, from, to)) {
      if (entry case {'start': final int start, 'end': final int end}) {
        blocks.add((start: start, end: end));
      } else if (_days(entry) case final range?) {
        days.add(range);
      }
    }
    return (blocks: blocks, days: days);
  }

  /// Marks an appointment of [events]; it is no calendar subscription.
  static const source = 'device:';

  static bool isSource(String? sourceId) => sourceId == source;

  /// The appointments themselves, with their titles: only for Famio without
  /// a server, which shows them on this device and keeps none of them.
  /// `free`: it takes none of the owner's time.
  static Future<List<({CalendarEvent event, bool free})>> events(
    Iterable<String> calendars,
    DateTime from,
    DateTime to,
  ) async {
    final events = <({CalendarEvent event, bool free})>[];
    for (final entry in await _times('events', calendars, from, to)) {
      void add(DateTime start, DateTime end, {bool allDay = false}) =>
          events.add((
            event: CalendarEvent(
              id: '$source${events.length}',
              title: entry['title'] as String? ?? '',
              start: start,
              end: end,
              allDay: allDay,
              sourceId: source,
            ),
            free: entry['free'] == true,
          ));
      if (entry case {'start': final int start, 'end': final int end}) {
        add(
          DateTime.fromMillisecondsSinceEpoch(start),
          DateTime.fromMillisecondsSinceEpoch(end),
        );
      } else if (_days(entry) case (:final first, :final last)) {
        add(
          DateTime(first.year, first.month, first.day),
          DateTime(last.year, last.month, last.day + 1),
          allDay: true,
        );
      }
    }
    return events;
  }

  static Future<List<Map<Object?, Object?>>> _times(
    String method,
    Iterable<String> calendars,
    DateTime from,
    DateTime to,
  ) => _list(method, {
    'calendars': [...calendars],
    'from': from.millisecondsSinceEpoch,
    'to': to.millisecondsSinceEpoch,
  });

  static Future<List<Map<Object?, Object?>>> _list(
    String method, [
    Map<String, Object?>? arguments,
  ]) async =>
      await _channel.invokeListMethod<Map<Object?, Object?>>(
        method,
        arguments,
      ) ??
      const [];

  static BusyDays? _days(Map<Object?, Object?> entry) {
    DateTime? day(Object? value) {
      final at = value is String ? DateTime.tryParse(value) : null;
      return at == null ? null : DateTime.utc(at.year, at.month, at.day);
    }

    final first = day(entry['first']);
    final last = day(entry['last']);
    return first == null || last == null ? null : (first: first, last: last);
  }
}
