import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// How long the device has been running, including the time it slept; null
/// where that is not known. Nobody can set this clock, unlike the time of
/// day (#734). Dart's own [Stopwatch] stands still while a phone sleeps, and
/// asking over a method channel would answer too late: whoever leaves the
/// app is gone before the answer is there.
Duration? deviceUptime() {
  try {
    return _read?.call();
  } catch (_) {
    return null;
  }
}

final Duration Function()? _read = switch (Abi.current()) {
  Abi.iosArm64 || Abi.iosX64 || Abi.macosArm64 || Abi.macosX64 => _apple(),
  Abi.androidArm ||
  Abi.androidArm64 ||
  Abi.androidX64 ||
  Abi.androidIA32 ||
  Abi.linuxArm64 ||
  Abi.linuxX64 => _linux(),
  _ => null,
};

/// `CLOCK_MONOTONIC_RAW`, what mach_continuous_time counts.
Duration Function() _apple() {
  final read = DynamicLibrary.process()
      .lookupFunction<Uint64 Function(Int), int Function(int)>(
        'clock_gettime_nsec_np',
      );
  return () => Duration(microseconds: read(4) ~/ 1000);
}

final class _Timespec extends Struct {
  @Long()
  external int seconds;
  @Long()
  external int nanoseconds;
}

/// `CLOCK_BOOTTIME`, what Android's SystemClock.elapsedRealtime() counts.
Duration Function() _linux() {
  final read = DynamicLibrary.process()
      .lookupFunction<
        Int Function(Int, Pointer<_Timespec>),
        int Function(int, Pointer<_Timespec>)
      >('clock_gettime');
  return () => using((arena) {
    final time = arena<_Timespec>();
    if (read(7, time) != 0) throw StateError('clock_gettime');
    return Duration(
      seconds: time.ref.seconds,
      microseconds: time.ref.nanoseconds ~/ 1000,
    );
  });
}
