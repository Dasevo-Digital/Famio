import 'dart:convert';

import 'package:famio/src/app.dart';
import 'package:famio/src/app_state.dart';
import 'package:famio/src/screens/admin_screens.dart';
import 'package:famio/src/screens/inbox_screen.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The e-mail inbox in the server administration: the mailbox without its
/// password, the approved senders (only members who may file into the
/// inbox) and what the last check found.
void main() {
  setUpAll(() => initializeDateFormatting('de'));

  const me = FamilyMember(
    id: 'm1',
    username: 'mama',
    displayName: 'Mama',
    isAdmin: true,
  );
  const kid = FamilyMember(
    id: 'k1',
    username: 'kid',
    displayName: 'Kid',
    role: MemberRole.child,
  );
  const grandma = FamilyMember(
    id: 'g1',
    username: 'oma',
    displayName: 'Oma',
    role: MemberRole.guest,
  );

  Map<String, Object?> info({String? lastError}) => {
    'configured': true,
    'enabled': true,
    'host': 'imap.example.com',
    'port': 993,
    'security': 'tls',
    'username': 'familie@example.org',
    'passwordSet': true,
    'folder': 'INBOX',
    'address': 'familie@example.org',
    'senders': [
      {'address': 'mama@example.org', 'memberId': me.id},
    ],
    'imported': 3,
    'unknown': 2,
    'unverified': 1,
    'waiting': 2,
    'failed': 1,
    'authservId': '',
    'seenAuthservId': 'mx.example.org',
    'seenAuthservCount': 4,
    'unreadable': 1,
    'running': false,
    'lastRun': '2026-12-01T08:00:00Z',
    'lastError': lastError,
  };

  Future<(AppState, List<http.Request>)> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({'tour.offered': true});
    FlutterSecureStorage.setMockInitialValues({});
    final requests = <http.Request>[];
    final api = FamioApiClient(
      'https://famio.test',
      token: 't',
      httpClient: MockClient((request) async {
        requests.add(request);
        final Object? answer = switch ((request.method, request.url.path)) {
          ('GET', '/api/members') => {
            'members': [
              for (final m in [me, kid, grandma]) m.toJson(),
            ],
          },
          ('GET', '/api/admin/mail') => info(),
          ('PUT', '/api/admin/mail') => info(),
          ('POST', '/api/admin/mail/check') => info(
            lastError:
                'Der Mailserver hat Benutzername oder Passwort '
                'abgelehnt.',
          ),
          _ => null,
        };
        return answer == null
            ? http.Response('{}', 404)
            : http.Response(
                jsonEncode(answer),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
      }),
    );
    final state = AppState();
    await state.init();
    final engine = SyncEngine(
      store: LocalStore.open(':memory:'),
      api: api,
      memberId: me.id,
    );
    await engine.refreshMembers();
    state
      ..me = me
      ..engine = engine;
    await tester.pumpWidget(FamioApp(state: state));
    await tester.pumpAndSettle();
    return (state, requests);
  }

  testWidgets('shows the mailbox without password and saves it', (
    tester,
  ) async {
    final (_, requests) = await open(tester);
    unawaitedDialog(tester);
    await tester.pumpAndSettle();

    expect(find.text('E-Mail-Eingang'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'imap.example.com'), findsOneWidget);
    expect(
      find.text('Passwort gespeichert – leer lassen, um es zu behalten'),
      findsOneWidget,
    );
    expect(find.textContaining('3 Mails übernommen'), findsOneWidget);
    expect(
      find.text(
        '2 Mails nicht freigegebener Absender liegen unberührt im Postfach.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('Absender-Prüfung'), findsWidgets);
    // Without the checking server nothing is filed (#639).
    expect(
      find.text(
        '2 Mails freigegebener Absender warten auf den prüfenden '
        'Mailserver.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextField, 'mama@example.org'), findsOneWidget);
    expect(find.textContaining('nicht vollständig abrufen'), findsOneWidget);
    expect(find.textContaining('nicht lesen kann'), findsOneWidget);
    expect(
      find.textContaining('mx.example.org hat 4 der letzten Mails'),
      findsOneWidget,
    );
    // Only helps when the provider stamps every mail (#626).
    expect(
      find.textContaining('jede eingehende Mail mit „Authentication-Results“'),
      findsOneWidget,
    );

    // The checking server of the newest mail is taken over with a tap.
    expect(
      find.textContaining('Ohne prüfenden Mailserver legt Famio keine Mails'),
      findsOneWidget,
    );
    final take = find.text('Übernehmen');
    await tester.ensureVisible(take);
    await tester.tap(take);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'mx.example.org'), findsOneWidget);
    expect(find.text('Übernehmen'), findsNothing);
    expect(find.textContaining('jede eingehende Mail'), findsNothing);

    // Only members who may file into the inbox can be chosen.
    await tester.tap(find.text('Absender hinzufügen'));
    await tester.pumpAndSettle();
    final added = find.widgetWithText(TextField, 'Absender-Adresse').last;
    await tester.enterText(added, 'schule@example.org');
    final picker = find.byType(DropdownButtonFormField<String>).last;
    await tester.ensureVisible(picker);
    await tester.tap(picker);
    await tester.pumpAndSettle();
    expect(find.text('Kid').last, findsOneWidget);
    expect(find.text('Oma'), findsNothing);
    await tester.tap(find.text('Kid').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Speichern'));
    await tester.pumpAndSettle();
    final put = requests.lastWhere((r) => r.method == 'PUT');
    final body = (jsonDecode(put.body) as Map).cast<String, Object?>();
    // An empty password keeps the stored one.
    expect(body['password'], '');
    expect(body['host'], 'imap.example.com');
    expect(body['authservId'], 'mx.example.org');
    expect(body['port'], 993);
    expect(body['senders'], [
      {'address': 'mama@example.org', 'memberId': me.id},
      {'address': 'schule@example.org', 'memberId': kid.id},
    ]);
    // Saving checks right away and shows what the server found.
    expect(requests.last.url.path, '/api/admin/mail/check');
    expect(
      find.text('Der Mailserver hat Benutzername oder Passwort abgelehnt.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('the inbox says where mails come from', (tester) async {
    final (state, _) = await open(tester);
    state.mailInboxAddress = 'familie@example.org';
    Navigator.of(
      tester.element(find.byType(Scaffold).first),
    ).push(MaterialPageRoute<void>(builder: (_) => const InboxScreen()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'E-Mails freigegebener Absender an familie@example.org',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
  });
}

/// Opens the dialog from the app's first page.
void unawaitedDialog(WidgetTester tester) {
  showMailInboxDialog(tester.element(find.byType(Scaffold).first));
}
