import 'dart:io';

import 'check_ci.dart' hide main;

/// Self-test of check_ci.dart without network, with GitHub's answers as
/// they were for 2.0.77 (#670): the tag's macOS build that never got a
/// machine counts as passed only if the same commit was green on main,
/// macOS included. Run by both CIs: `dart tool/check_ci_test.dart`.
void main() {
  const sha = '096ed8bf';
  Map<String, Object?> run(
    String path, {
    String conclusion = 'success',
    String status = 'completed',
    String? commit = sha,
  }) => {
    'path': path,
    'status': status,
    'conclusion': conclusion,
    'head_sha': commit,
  };
  Map<String, Object?> job(
    String name, {
    String? conclusion = 'success',
    String status = 'completed',
    bool machine = true,
  }) => {
    'name': name,
    'status': status,
    'conclusion': conclusion,
    'runner_name': machine ? 'GitHub Actions 1' : '',
    'steps': machine ? [{}, {}] : [],
  };

  final tag = run(appReleaseWorkflow, conclusion: 'failure');
  final others = [
    for (final t in ['windows, windows-latest', 'android, ubuntu-24.04'])
      job('build ($t)'),
  ];
  Map<String, Object?> mac({
    String? conclusion = 'cancelled',
    bool machine = false,
  }) => job(
    'build (macos, macos-latest)',
    conclusion: conclusion,
    machine: machine,
  );
  final green = run(testWorkflow);
  final apple = job('native (apple, macos-latest)');
  final linux = job('native (linux, ubuntu-24.04)');

  var failed = 0;
  void check(String what, bool expected, bool actual) {
    if (actual == expected) return;
    failed++;
    stderr.writeln('$what: expected $expected, got $actual');
  }

  bool covered({
    Map<String, Object?>? release,
    List<Map<String, Object?>>? jobs,
    Map<String, Object?>? tests,
    List<Map<String, Object?>>? testJobs,
  }) => coveredByMain(
    release ?? tag,
    jobs ?? [...others, mac()],
    tests: tests ?? green,
    testJobs: testJobs ?? [linux, apple],
  );

  check('2.0.77: no machine, main green on macOS', true, covered());

  // The macOS build of the tag really ran: its result counts.
  for (final conclusion in ['failure', 'cancelled', 'timed_out']) {
    check(
      'macOS build ended with $conclusion on a machine',
      false,
      covered(
        jobs: [
          ...others,
          mac(conclusion: conclusion, machine: true),
        ],
      ),
    );
  }

  // Something else is missing or broken as well.
  check(
    'another build failed too',
    false,
    covered(
      jobs: [
        job('build (windows, windows-latest)', conclusion: 'failure'),
        mac(),
      ],
    ),
  );
  check(
    'another build got no machine',
    false,
    covered(
      jobs: [
        job(
          'build (windows, windows-latest)',
          conclusion: 'cancelled',
          machine: false,
        ),
      ],
    ),
  );
  check(
    'two builds got no machine',
    false,
    covered(
      jobs: [
        job(
          'build (linux-arm64, ubuntu-24.04-arm)',
          conclusion: 'cancelled',
          machine: false,
        ),
        mac(),
      ],
    ),
  );
  check(
    'the tag check still runs',
    false,
    covered(release: run(appReleaseWorkflow, status: 'in_progress')),
  );

  // Main does not stand in for it.
  check(
    'main failed',
    false,
    covered(tests: run(testWorkflow, conclusion: 'failure')),
  );
  check(
    'main still runs',
    false,
    covered(tests: run(testWorkflow, status: 'in_progress')),
  );
  check(
    'main tested another commit',
    false,
    covered(tests: run(testWorkflow, commit: 'b15477fa')),
  );
  check(
    'no commit given',
    false,
    covered(
      release: run(appReleaseWorkflow, conclusion: 'failure', commit: null),
      tests: run(testWorkflow, commit: null),
    ),
  );
  check(
    'main had no machine for macOS either',
    false,
    covered(
      testJobs: [
        linux,
        job(
          'native (apple, macos-latest)',
          conclusion: 'cancelled',
          machine: false,
        ),
      ],
    ),
  );
  check(
    'main skipped macOS',
    false,
    covered(
      testJobs: [
        linux,
        job(
          'native (apple, macos-latest)',
          conclusion: 'skipped',
          machine: false,
        ),
      ],
    ),
  );
  check('main has no macOS job', false, covered(testJobs: [linux]));
  // Green as a whole is not enough: the macOS job itself has to have run.
  for (final (conclusion, machine) in [('failure', true), ('success', false)]) {
    check(
      'main: macOS $conclusion, machine: $machine',
      false,
      covered(
        testJobs: [
          job(
            'native (apple, macos-latest)',
            conclusion: conclusion,
            machine: machine,
          ),
        ],
      ),
    );
  }

  // Only the app's check at the tag, only the tests of main.
  const other = '.github/workflows/server-release.yml';
  check(
    'another check than the app builds',
    false,
    covered(release: run(other, conclusion: 'failure')),
  );
  check('another run than the tests', false, covered(tests: run(other)));

  // Main's own macOS job has no stand-in.
  check(
    'the tests of main lack their machine',
    false,
    covered(
      release: run(testWorkflow, conclusion: 'cancelled'),
      jobs: [
        job(
          'native (apple, macos-latest)',
          conclusion: 'cancelled',
          machine: false,
        ),
      ],
    ),
  );

  if (failed > 0) exit(1);
  stdout.writeln('The release gate only lets a missing macOS machine pass.');
}
