// Moves the date by CLOCK_SHIFT seconds for the program it is preloaded
// into: only CLOCK_REALTIME, so that timers go on as they are (with
// libfaketime Dart's timers stand still).
#define _GNU_SOURCE
#include <stdlib.h>
#include <sys/syscall.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static long shift(void) {
  static long seconds;
  static int known;
  if (!known) {
    const char *value = getenv("CLOCK_SHIFT");
    seconds = value ? atol(value) : 0;
    known = 1;
  }
  return seconds;
}

int clock_gettime(clockid_t clock, struct timespec *t) {
  int result = syscall(SYS_clock_gettime, clock, t);
  if (!result && (clock == CLOCK_REALTIME || clock == CLOCK_REALTIME_COARSE)) {
    t->tv_sec += shift();
  }
  return result;
}

int gettimeofday(struct timeval *restrict v, void *restrict zone) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  if (v) {
    v->tv_sec = t.tv_sec;
    v->tv_usec = t.tv_nsec / 1000;
  }
  return 0;
}

time_t time(time_t *p) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  if (p) *p = t.tv_sec;
  return t.tv_sec;
}
