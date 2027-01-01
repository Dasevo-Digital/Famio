import 'dart:async';

import 'package:famio_shared/famio_shared.dart';
import 'package:timezone/timezone.dart' as tz;

import '../background.dart';
import '../accounts.dart';
import '../record_store.dart';

/// Books the weekly pocket money on each payday, also for days the server
/// was off (see [PocketMoneyDue], which Famio without a server uses too).
class AllowanceJob {
  AllowanceJob({
    required this.records,
    required this.accounts,
    required this.location,
    this.onChanged,
  });

  final RecordStore records;
  final Accounts accounts;
  final tz.Location Function() location;
  final void Function()? onChanged;

  Timer? _timer;

  void start() {
    _tick();
    _timer = Timer.periodic(const Duration(hours: 1), (_) => _tick());
  }

  void _tick() => inBackground('taschengeld', run);

  void stop() => _timer?.cancel();

  /// Returns how many bookings were made.
  int run({DateTime? now}) {
    final today = now ?? tz.TZDateTime.now(location());
    final zone = location();
    final due = PocketMoneyDue.on(
      DateTime(today.year, today.month, today.day),
      allowances: records.all(Collections.allowances).map(Allowance.fromRecord),
      vacations: records.all(Collections.vacations).map(Vacation.fromRecord),
      members: {for (final m in accounts.members()) m.id},
      known: (id) => records.get(Collections.moneyEntries, id) != null,
      at: (d) => tz.TZDateTime(zone, d.year, d.month, d.day, 8),
    );
    if (due.paused.isNotEmpty) {
      records.markDeletedAsServer(Collections.moneyEntries, due.paused);
    }
    if (due.bookings.isEmpty) return 0;
    records.writeAsServer([
      for (final entry in due.bookings)
        SyncRecord(
          collection: Collections.moneyEntries,
          id: entry.id,
          data: entry.toData(),
          updatedAt: 0,
        ),
    ]);
    onChanged?.call();
    return due.bookings.length;
  }
}
