import 'dart:convert';

import 'package:famio_client/famio_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// What the care accesses share comes with the members and is kept for use
/// without a connection (#722).
void main() {
  test(
    'kept with the members, forgotten when the server no longer tells',
    () async {
      Object? care = [
        {
          'memberId': 'ute',
          'createdBy': 'mama',
          'scope': {
            'from': '2027-01-01T00:00:00.000Z',
            'until': '2027-01-04T00:00:00.000Z',
            'medicationIds': ['med'],
          },
        },
      ];
      final store = LocalStore.open(':memory:');
      SyncEngine open() => SyncEngine(
        store: store,
        api: FamioApiClient(
          'http://localhost',
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({
                'members': [
                  {'id': 'mama', 'username': 'mama', 'displayName': 'Mama'},
                ],
                'care': ?care,
              }),
              200,
              headers: {'content-type': 'application/json'},
            ),
          ),
        ),
        memberId: 'mama',
      );
      final engine = open();
      expect(engine.careAccesses, isNull);
      await engine.refreshMembers();
      expect(engine.careAccesses!.single.scope.medicationIds, ['med']);
      final later = open().careAccesses!.single;
      expect((later.memberId, later.createdBy), ('ute', 'mama'));
      expect(later.scope.until, DateTime.utc(2027, 1, 4));

      // An older server, or no longer an adult.
      care = null;
      await engine.refreshMembers();
      expect(engine.careAccesses, isNull);
      expect(open().careAccesses, isNull);
      await engine.dispose();
      store.close();
    },
  );
}
