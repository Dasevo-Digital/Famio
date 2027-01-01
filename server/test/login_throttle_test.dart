import 'package:famio_server/famio_server.dart';
import 'package:test/test.dart';

void main() {
  var now = DateTime(2026, 9, 27, 12);
  LoginThrottle throttle() => LoginThrottle(clock: () => now);

  setUp(() => now = DateTime(2026, 9, 27, 12));

  test('a mistyping member is slowed down after five tries', () {
    final t = throttle();
    for (var i = 0; i < 4; i++) {
      t.failed('1.2.3.4', 'mama');
    }
    expect(t.blockedFor('1.2.3.4', 'mama'), isNull);
    t.failed('1.2.3.4', 'mama');
    expect(t.blockedFor('1.2.3.4', 'Mama'), isNotNull);
    // Others are not affected.
    expect(t.blockedFor('1.2.3.4', 'papa'), isNull);
    expect(t.blockedFor('5.6.7.8', 'mama'), isNull);
    now = now.add(const Duration(seconds: 31));
    expect(t.blockedFor('1.2.3.4', 'mama'), isNull);
  });

  test('trying many accounts from one address is blocked', () {
    final t = throttle();
    for (var i = 0; i < 20; i++) {
      t.failed('1.2.3.4', 'user$i');
    }
    expect(t.blockedFor('1.2.3.4', 'jemand-neues'), isNotNull);
    expect(t.blockedFor('5.6.7.8', 'jemand-neues'), isNull);
  });

  test('guessing one account from many addresses is blocked', () {
    final t = throttle();
    for (var i = 0; i < 20; i++) {
      t.failed('10.0.0.$i', 'mama');
    }
    expect(t.blockedFor('10.0.1.1', 'mama'), isNotNull);
    expect(t.blockedFor('10.0.1.1', 'papa'), isNull);
  });

  test('flooding with made-up names does not lift a block', () {
    final t = throttle();
    for (var i = 0; i < 6; i++) {
      t.failed('1.2.3.4', 'mama');
    }
    for (var i = 0; i < 12000; i++) {
      t.failed('9.9.${i ~/ 250}.${i % 250}', 'fake$i');
    }
    expect(t.blockedFor('1.2.3.4', 'mama'), isNotNull);
  });

  test('a success forgives only that address and account', () {
    final t = throttle();
    for (var i = 0; i < 4; i++) {
      t.failed('1.2.3.4', 'mama');
    }
    t.succeeded('1.2.3.4', 'mama');
    t.failed('1.2.3.4', 'mama');
    expect(t.blockedFor('1.2.3.4', 'mama'), isNull);
  });

  test('old failures are forgotten after an hour', () {
    final t = throttle();
    for (var i = 0; i < 4; i++) {
      t.failed('1.2.3.4', 'mama');
    }
    now = now.add(const Duration(hours: 2));
    t.failed('1.2.3.4', 'mama');
    expect(t.blockedFor('1.2.3.4', 'mama'), isNull);
  });

  test('a stranger cannot lock the owner out of the account', () {
    final t = throttle();
    t.succeeded('192.168.1.5', 'mama'); // Mama's own network.
    for (var i = 0; i < 25; i++) {
      t.failed('10.0.0.$i', 'mama');
    }
    // Guessing from elsewhere is blocked, Mama's address is not …
    expect(t.blockedFor('10.0.1.1', 'mama'), isNotNull);
    expect(t.blockedFor('192.168.1.5', 'mama'), isNull);
    // … but mistyping there is still slowed down.
    for (var i = 0; i < 5; i++) {
      t.failed('192.168.1.5', 'mama');
    }
    expect(t.blockedFor('192.168.1.5', 'mama'), isNotNull);
  });

  test('trust is per account and ends after a while', () {
    final t = throttle();
    t.succeeded('192.168.1.5', 'mama');
    for (var i = 0; i < 20; i++) {
      t.failed('10.0.0.$i', 'papa');
    }
    // Mama's address is not trusted for Papa's account.
    expect(t.blockedFor('192.168.1.5', 'papa'), isNotNull);

    now = now.add(const Duration(days: 31));
    for (var i = 0; i < 20; i++) {
      t.failed('10.0.0.$i', 'mama');
    }
    expect(t.blockedFor('192.168.1.5', 'mama'), isNotNull);
  });

  test('others at the same address do not keep a known account out (#719)', () {
    final t = throttle();
    t.succeeded('1.2.3.4', 'mama');
    for (var i = 0; i < 20; i++) {
      t.failed('1.2.3.4', 'user$i');
    }
    expect(t.blockedFor('1.2.3.4', 'mama'), isNull);
    expect(t.blockedFor('1.2.3.4', 'papa'), isNotNull);
    // Her own mistakes still count there.
    for (var i = 0; i < 5; i++) {
      t.failed('1.2.3.4', 'mama');
    }
    expect(t.blockedFor('1.2.3.4', 'mama'), isNotNull);
  });

  test('the same wrong credentials count once a day (#719)', () {
    final t = throttle();
    for (var i = 0; i < 50; i++) {
      t.failedOnce('1.2.3.4', 'mama', 'old');
    }
    for (var i = 0; i < 3; i++) {
      t.failedOnce('1.2.3.4', 'mama', 'other $i');
    }
    expect(t.blockedFor('1.2.3.4', 'mama'), isNull);
    t.failedOnce('1.2.3.4', 'mama', 'the fifth');
    expect(t.blockedFor('1.2.3.4', 'mama'), isNotNull);
    // For another account it is another attempt.
    for (var i = 0; i < 5; i++) {
      t.failedOnce('1.2.3.4', 'papa$i', 'old');
    }
    now = now.add(const Duration(hours: 25));
    for (var i = 0; i < 4; i++) {
      t.failedOnce('5.6.7.8', 'mama', 'new $i');
    }
    t.failedOnce('5.6.7.8', 'mama', 'old');
    expect(t.blockedFor('5.6.7.8', 'mama'), isNotNull);
  });

  test('what is remembered stays small and goes again (#730)', () {
    final long = throttle()
      ..failedOnce('1.2.3.4', 'x' * 100000, 'y' * 100000)
      ..succeeded('1.2.3.4', 'z' * 100000);
    expect(long.remembered, 5);
    expect(long.rememberedChars, lessThan(500));

    final t = throttle();
    for (var i = 0; i < 6; i++) {
      t.failed('1.2.3.4', 'mama');
    }
    for (var i = 0; i < 12000; i++) {
      final address = '9.9.${i ~/ 250}.${i % 250}';
      t.failedOnce(address, 'fake$i', 'guess $i');
      t.succeeded('8.8.${i ~/ 250}.${i % 250}', 'real$i');
    }
    // At most so many of each kind, and the block is still there.
    expect(t.remembered, lessThanOrEqualTo(30000));
    expect(t.blockedFor('1.2.3.4', 'mama'), isNotNull);

    // Forgotten ones go with the next one, not only once it is full.
    now = now.add(const Duration(days: 31));
    t.failed('1.2.3.4', 'papa');
    expect(t.remembered, 3);
  });

  group('attempts at the same time (#478)', () {
    /// Starts [n] attempts at once; [right] are those that succeed. Returns
    /// how each ended.
    Future<List<String>> wave(
      LoginThrottle t,
      int n, {
      Set<int> right = const {},
      String Function(int i)? address,
      String Function(int i)? name,
      void Function()? onCheck,
    }) => Future.wait([
      for (var i = 0; i < n; i++)
        () async {
          try {
            final ok = await t.attempt(
              address?.call(i) ?? '1.2.3.4',
              name?.call(i) ?? 'mama',
              () async {
                onCheck?.call();
                await Future<void>.delayed(const Duration(milliseconds: 2));
                return right.contains(i) ? true : null;
              },
            );
            return ok == null ? 'wrong' : 'right';
          } on TooManyAttempts {
            return 'refused';
          }
        }(),
    ]);
    Map<String, int> tally(List<String> r) => {
      for (final k in r.toSet()) k: r.where((x) => x == k).length,
    };

    test('get as far as one after the other', () async {
      var checks = 0;
      final r = await wave(throttle(), 60, onCheck: () => checks++);
      expect(tally(r), {'wrong': 5, 'refused': 55});
      expect(checks, 5);
    });

    test('a guess beyond the free ones is not even checked', () async {
      final r = await wave(throttle(), 60, right: {40});
      expect(r[40], 'refused');
    });

    test('over many names from one address: twenty', () async {
      final r = await wave(throttle(), 60, name: (i) => 'user$i');
      expect(tally(r), {'wrong': 20, 'refused': 40});
    });

    test('at one account from many addresses: twenty', () async {
      final r = await wave(throttle(), 60, address: (i) => '10.0.0.$i');
      expect(tally(r), {'wrong': 20, 'refused': 40});
    });

    test('that are right all pass, a few at a time', () async {
      var checking = 0, most = 0;
      final t = throttle();
      final r = await Future.wait([
        for (var i = 0; i < 12; i++)
          t.attempt('1.2.3.4', 'mama', () async {
            most = most < ++checking ? checking : most;
            await Future<void>.delayed(const Duration(milliseconds: 2));
            checking--;
            return true;
          }),
      ]);
      expect(r, everyElement(isTrue));
      expect(most, 5);
    });

    test('after a block one at a time', () async {
      final t = throttle();
      await wave(t, 5);
      now = now.add(const Duration(seconds: 31));
      expect(tally(await wave(t, 10)), {'wrong': 1, 'refused': 9});
    });

    test('an error counts as neither and frees its place', () async {
      final t = throttle();
      for (var i = 0; i < 10; i++) {
        await expectLater(
          t.attempt<bool>('1.2.3.4', 'mama', () => throw StateError('x')),
          throwsStateError,
        );
      }
      expect(tally(await wave(t, 1)), {'wrong': 1});
    });
  });
}
