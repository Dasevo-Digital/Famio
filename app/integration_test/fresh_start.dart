import 'package:famio/src/data/device_databases.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Set by `tool/integration_tests.sh`, whose servers are thrown away after
/// each test: a session left over from an aborted run would point at a
/// server that is gone, so every test starts signed out.
const _freshStart = bool.fromEnvironment('FAMIO_FRESH_START');

/// Forgets the saved server and member (call before `AppState.init`).
///
/// Famio asks for notifications where it needs them (#503), once per
/// device. In these runs nobody answers the system's question (on the Mac
/// it would wait forever), so the device counts as asked; tests of the
/// question itself use widget tests.
Future<void> freshStart() async {
  final prefs = await SharedPreferences.getInstance();
  if (_freshStart) {
    await prefs.clear();
    // A run that broke off leaves its data without a server, which Famio
    // finds also without the preferences (#641).
    final support = (await getApplicationSupportDirectory()).path;
    final left = DeviceDatabases.localIds(support).length;
    // ignore: avoid_print
    if (left > 0) print('E2E: $left Datenbank(en) ohne Server entfernt');
    DeviceDatabases.deleteLocal(support);
  }
  await prefs.setBool('notifications.asked', true);
}
