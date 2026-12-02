import 'package:famio/src/app_state.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';

/// iOS answers a home network address Famio may not reach with "no route
/// to host" or a time-out; the family only read "no network connection"
/// and did not learn about the switch in the settings (#498).
void main() {
  ApiError network(String raw) =>
      ApiError(0, 'network', ClientTexts.unreachable(raw));

  test('a blocked home network address on iOS names the setting', () {
    for (final input in ['192.168.1.20', 'famio.fritz.box', 'nas.local']) {
      for (final raw in ['No route to host', 'timed out']) {
        final e = AppState.withLocalNetworkHint(network(raw), input, ios: true);
        expect(e.message, startsWith(ClientTexts.unreachable(raw)));
        expect(e.message.split('\n'), hasLength(2), reason: '$input $raw');
        expect(e.code, 'network');
      }
    }
  });

  test('everything else keeps its message', () {
    final cases = [
      // Not on iOS.
      (network('No route to host'), '192.168.1.20', false),
      // An internet name: no local network permission involved.
      (network('timed out'), 'famio.example.org', true),
      // A typo is a typo.
      (network('Failed host lookup'), '192.168.1.20', true),
      // Not a network failure.
      (ApiError(0, 'not_famio', ClientTexts.notFamio), '192.168.1.20', true),
      // No host at all.
      (network('No route to host'), 'https://', true),
    ];
    for (final (error, input, ios) in cases) {
      expect(
        AppState.withLocalNetworkHint(error, input, ios: ios).message,
        error.message,
        reason: '$input ${error.code}',
      );
    }
  });
}
