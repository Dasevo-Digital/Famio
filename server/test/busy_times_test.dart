import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:famio_server/famio_server.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:shelf/shelf.dart';
import 'package:test/test.dart';

/// Busy times of the family's phones (#691): only times get in, everyone
/// tells only their own, and only adults and children receive them.
void main() {
  late FamioServerApp app;
  late FamilyMember mama, papa, kid, guest, home;
  late Map<String, String> tokens;

  setUp(() {
    app = FamioServerApp.inMemory();
    FamilyMember member(
      String name, {
      MemberRole role = MemberRole.adult,
      bool admin = false,
    }) => app.accounts.create(
      username: name,
      displayName: name,
      isAdmin: admin,
      role: role,
    );
    mama = member('mama', admin: true);
    papa = member('papa');
    kid = member('kid', role: MemberRole.child);
    guest = member('oma', role: MemberRole.guest);
    home = member('home', role: MemberRole.service);
    tokens = {
      for (final m in [mama, papa, kid, guest, home])
        m.id: app.accounts.createSession(m.id),
    };
  });
  tearDown(() async {
    await app.close();
    Directory(app.dataDir).deleteSync(recursive: true);
  });

  Future<(int, String)> call(
    FamilyMember who,
    String method,
    String path, [
    Object? body,
  ]) async {
    final response = await app.handler(
      Request(
        method,
        Uri.parse('http://famio.test/$path'),
        headers: {
          'authorization': 'Bearer ${tokens[who.id]}',
          'content-type': 'application/json',
        },
        body: body == null ? null : jsonEncode(body),
      ),
    );
    return (response.statusCode, await response.readAsString());
  }

  /// As an app syncs; an older one ([old]) sends neither `resettable` nor
  /// `deferInvalidFiles`.
  Future<SyncResponse> sync(
    FamilyMember who, {
    List<SyncRecord> changes = const [],
    int since = 0,
    bool old = false,
  }) async {
    final (status, body) = await call(who, 'POST', 'api/sync', {
      ...SyncRequest(
        since: since,
        changes: changes,
        resettable: !old,
        deferInvalidFiles: !old,
      ).toJson(),
    });
    expect(status, 200, reason: body);
    return SyncResponse.fromJson((jsonDecode(body) as Map).cast());
  }

  final now = DateTime.now().toUtc();
  final today = DateTime.utc(now.year, now.month, now.day);
  int at(int day, int hour) =>
      today.add(Duration(days: day, hours: hour)).millisecondsSinceEpoch;
  const device = '0123456789abcdef0123';

  SyncRecord busy(
    FamilyMember of, {
    String device = device,
    int day = 1,
    int? updatedAt,
    int rev = 0,
    Map<String, Object?> extra = const {},
  }) {
    final read = updatedAt ?? DateTime.now().millisecondsSinceEpoch;
    return SyncRecord(
      collection: Collections.busyTimes,
      id: BusyTimes.recordId(of.id, device),
      data: {
        ...BusyTimes.of(
          id: '',
          memberId: of.id,
          from: at(0, 0),
          to: at(56, 0),
          blocks: [(start: at(day, 9), end: at(day, 12))],
          days: [(first: today, last: today)],
          updatedAt: read,
        ).toData(),
        ...extra,
      },
      updatedAt: read,
      rev: rev,
    );
  }

  SyncRecord? stored(FamilyMember of) =>
      app.records.get(Collections.busyTimes, busy(of).id);

  Iterable<SyncRecord> received(SyncResponse r) =>
      r.changes.where((c) => c.collection == Collections.busyTimes);

  test('nothing but times is stored, whatever an app sends', () async {
    final sent = busy(
      papa,
      extra: {
        'title': 'Vorstellungsgespräch',
        'location': 'Hafenstraße',
        'calendars': ['Arbeit'],
        'ext:notes': 'Bewerbung',
        'visibleTo': [papa.id],
      },
    );
    final answer = await sync(papa, changes: [sent]);
    expect(answer.refused, isEmpty);
    expect(answer.blocked, isEmpty);
    final data = stored(papa)!.data;
    expect(data.keys, {
      'memberId',
      'from',
      'to',
      'blocks',
      'days',
      'updatedAt',
    });
    // Nor anywhere else in the database.
    final all = [
      for (final table in ['records', 'trash', 'notices'])
        jsonEncode([
          for (final row in app.db.select('SELECT * FROM $table')) '$row',
        ]),
    ].join();
    expect(all, contains('blocks'));
    for (final word in ['Vorstellung', 'Hafen', 'Arbeit', 'Bewerbung']) {
      expect(all, isNot(contains(word)), reason: word);
    }
    // A deletion leaves no copy of it either.
    await sync(
      papa,
      changes: [
        sent.copyWith(
          deleted: true,
          data: {'deletionSnapshot': sent.data},
          updatedAt: sent.updatedAt + 1,
        ),
      ],
    );
    expect(stored(papa)!.deleted, isTrue);
    expect(app.db.select('SELECT * FROM trash'), isEmpty);
  });

  test('what is no time is held back, the rest of the sync goes on', () async {
    final answer = await sync(
      papa,
      changes: [
        busy(
          papa,
          extra: {
            'blocks': ['Zahnarzt'],
          },
        ),
        SyncRecord(
          collection: Collections.notes,
          id: 'note',
          data: const {'title': 'Milch'},
          updatedAt: now.millisecondsSinceEpoch,
        ),
      ],
    );
    expect(answer.blocked.single.code, 'invalid_record');
    expect(stored(papa), isNull);
    expect(app.records.get(Collections.notes, 'note'), isNotNull);
  });

  test(
    'adults and children receive them, guests and services do not',
    () async {
      await sync(papa, changes: [busy(papa)]);
      for (final m in [mama, papa, kid]) {
        expect(received(await sync(m)), hasLength(1), reason: m.username);
      }
      for (final m in [guest, home]) {
        expect(received(await sync(m)), isEmpty, reason: m.username);
        expect(
          app.records.all(Collections.busyTimes, visibleToMember: m.id),
          isEmpty,
          reason: m.username,
        );
      }
      // An app that does not know the collection gets it like any other.
      expect(received(await sync(mama, old: true)), hasLength(1));
    },
  );

  test('everyone writes only their own', () async {
    final first = busy(papa);
    await sync(papa, changes: [first]);
    await sync(kid, changes: [busy(kid)]);
    expect(stored(kid)!.deleted, isFalse, reason: 'children too');
    final kept = stored(papa)!;

    final later = first.updatedAt + 1000;
    for (final (name, who, change) in [
      (
        'an adult changes',
        mama,
        busy(papa, day: 3, updatedAt: later, rev: kept.rev),
      ),
      (
        'an adult deletes',
        mama,
        kept.copyWith(deleted: true, data: const {}, updatedAt: later),
      ),
      (
        'under the own id, for someone else',
        mama,
        SyncRecord(
          collection: Collections.busyTimes,
          id: BusyTimes.recordId(mama.id, device),
          data: busy(papa).data,
          updatedAt: later,
        ),
      ),
      (
        'under the id of someone else',
        mama,
        SyncRecord(
          collection: Collections.busyTimes,
          id: BusyTimes.recordId(kid.id, 'ffffffffffffffff'),
          data: busy(mama).data,
          updatedAt: later,
        ),
      ),
      (
        'words in the id',
        mama,
        SyncRecord(
          collection: Collections.busyTimes,
          id: '${mama.id}-Zahnarzt',
          data: busy(mama).data,
          updatedAt: later,
        ),
      ),
      ('a guest', guest, busy(guest)),
      ('a service account', home, busy(home)),
      ('a child for a parent', kid, busy(papa, day: 4, updatedAt: later)),
    ]) {
      final answer = await sync(who, changes: [change]);
      expect(answer.refused.single.code, 'not_allowed', reason: name);
      expect(stored(papa)!.data, kept.data, reason: name);
      expect(stored(papa)!.deleted, isFalse, reason: name);
    }
    expect(app.records.all(Collections.busyTimes), hasLength(2));
  });

  test('a newer reading replaces the older without a conflict', () async {
    final first = busy(papa);
    await sync(papa, changes: [first]);
    // From an older revision, as after a while offline.
    await sync(
      papa,
      changes: [busy(papa, day: 5, updatedAt: first.updatedAt + 10)],
    );
    // And one that comes too late.
    await sync(
      papa,
      changes: [busy(papa, day: 6, updatedAt: first.updatedAt - 10)],
    );
    expect(BusyTimes.fromRecord(stored(papa)!).blocks.single.start, at(5, 9));
    expect(app.records.all(Collections.conflicts), isEmpty);
    expect(app.db.select('SELECT * FROM notices'), isEmpty);
  });

  test('nobody has read their calendar in the future', () async {
    final far = DateTime.now().add(const Duration(days: 400));
    await sync(
      papa,
      changes: [
        busy(papa, extra: {'updatedAt': far.millisecondsSinceEpoch}),
      ],
    );
    expect(
      stored(papa)!.data['updatedAt'],
      lessThanOrEqualTo(DateTime.now().millisecondsSinceEpoch),
    );
  });

  test('what no phone confirms goes after 30 days', () async {
    await sync(papa, changes: [busy(papa)]);
    final rev = (await sync(mama)).rev;
    final read = DateTime.now();
    expect(
      app.records.expireBusyTimes(now: read.add(const Duration(days: 29))),
      0,
    );
    expect(
      app.records.expireBusyTimes(now: read.add(const Duration(days: 31))),
      1,
    );
    expect(stored(papa)!.deleted, isTrue);
    expect(received(await sync(mama, since: rev)).single.deleted, isTrue);
    expect(app.db.select('SELECT * FROM trash'), isEmpty);
  });

  test('whoever becomes a guest shares none any more', () async {
    await sync(papa, changes: [busy(papa)]);
    await sync(kid, changes: [busy(kid)]);
    final (status, body) = await call(
      mama,
      'PATCH',
      'api/admin/users/${papa.id}',
      {'role': 'guest'},
    );
    expect(status, 200, reason: body);
    expect(stored(papa)!.deleted, isTrue);
    expect(stored(kid)!.deleted, isFalse);
  });

  test('they go with the account, from every phone', () async {
    await sync(
      papa,
      changes: [
        busy(papa),
        busy(papa, device: 'a' * 20),
      ],
    );
    await sync(kid, changes: [busy(kid)]);
    final (status, body) = await call(
      mama,
      'DELETE',
      'api/admin/users/${papa.id}',
    );
    expect(status, 200, reason: body);
    expect(
      [
        for (final r in app.records.all(Collections.busyTimes))
          r.data['memberId'],
      ],
      [kid.id],
    );
  });

  test('other calendars and Home Assistant never show them', () async {
    await sync(papa, changes: [busy(papa)]);
    final feed = CalendarFeeds(
      app.db,
    ).create(mama.id, name: 'Famio', scope: FeedScope.all);
    for (final path in [
      'api/calendar/occurrences?from=${today.toIso8601String()}'
          '&to=${today.add(const Duration(days: 7)).toIso8601String()}',
      'api/overview',
      'ical/${feed.path.split('/').last}',
    ]) {
      for (final who in [mama, home]) {
        final (status, body) = await call(who, 'GET', path);
        expect(status, 200, reason: '$path $body');
        expect(body, isNot(contains('${at(1, 9)}')), reason: path);
        expect(body, isNot(contains('BEGIN:VEVENT')), reason: path);
        expect(body, isNot(contains('T09')), reason: path);
      }
    }
  });

  test('a data export holds what the person may read', () async {
    await sync(papa, changes: [busy(papa)]);
    Future<Archive> unzip(File file) async {
      final zip = ZipDecoder().decodeBytes(await file.readAsBytes());
      file.deleteSync();
      return zip;
    }

    for (final (name, file, there) in [
      ('the family', app.exports.family, true),
      ('Papa', () => app.exports.member(papa), true),
      ('the child', () => app.exports.member(kid), true),
      ('the guest', () => app.exports.member(guest), false),
    ]) {
      final zip = await unzip(await file());
      expect(
        zip.findFile('records/busy_times.json') != null,
        there,
        reason: name,
      );
    }
  });
}
