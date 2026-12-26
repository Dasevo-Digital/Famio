import 'dart:convert';
import 'dart:io';

/// Checks that the tests and release checks of a release commit passed,
/// before tool/publish_gitea_release.sh publishes it: on Gitea (its own
/// runner, `.gitea/workflows/ci.yml`) and on GitHub (the mirror, with the
/// native builds). Without this, 2.0.18 went out while two of its jobs had
/// never run.
///
///   GITHUB_TOKEN=… GITEA_TOKEN=… GITEA_API=https://…/api/v1/repos/<owner>/<repo> \
///     dart tool/check_ci.dart v2.0.19
///
/// Both tokens only need to read. Every workflow below must have a finished,
/// successful run for the commit; a run still going or one that failed or
/// was cancelled stops the release.
///
/// A job GitHub never gave a machine (macOS runners ran out for 2.0.23,
/// 2.0.32, 2.0.76 and 2.0.77) is not a failed check. The tag's macOS build
/// then counts as passed if the tests of the same commit on main did, with
/// their own macOS job on a real machine ([coveredByMain], #670); the app
/// itself comes from release.sh anyway. For any other such job:
/// with GITHUB_RERUN_TOKEN (fine-grained,
/// "Actions: Read and write" on the repository) such runs are started again
/// and awaited (at most FAMIO_CI_WAIT_MINUTES, default 90); without it the
/// report says so, with the run to restart by hand.
Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Aufruf: GITHUB_TOKEN=… dart tool/check_ci.dart <tag>');
    exit(64);
  }
  final env = Platform.environment;
  final missing = [
    for (final name in ['GITHUB_TOKEN', 'GITEA_TOKEN', 'GITEA_API'])
      if ((env[name] ?? '').isEmpty) name,
  ];
  if (missing.isNotEmpty) {
    stderr.writeln('Es fehlt: ${missing.join(', ')}');
    exit(64);
  }
  final sha = Process.runSync('git', ['rev-list', '-n1', args.single]);
  if (sha.exitCode != 0) {
    stderr.writeln('${args.single}: ${sha.stderr}'.trim());
    exit(65);
  }
  final commit = '${sha.stdout}'.trim();
  final github = _GitHub(env['GITHUB_TOKEN']!, env['GITHUB_RERUN_TOKEN']);
  final wait = Duration(
    minutes: int.tryParse(env['FAMIO_CI_WAIT_MINUTES'] ?? '') ?? 90,
  );
  // Run id → the attempt that lacked a machine and was started again.
  final rerun = <int, int>{};
  final deadline = DateTime.now().add(wait);
  late List<String> problems;
  // What passed without its macOS job, for the report.
  var covered = <Map<String, Object?>, String>{};
  while (true) {
    final runs = await github.runs(commit);
    problems = checkRuns(runs);
    // Runs whose only unfinished jobs never got a machine.
    final idle = <Map<String, Object?>, List<String>>{};
    covered = {};
    final newest = newestRuns(runs);
    for (final run in newest.values) {
      if (run['status'] != 'completed' || run['conclusion'] == 'success') {
        continue;
      }
      final jobs = await github.jobs(run['id'] as int);
      final names = withoutRunner(jobs);
      if (names.isEmpty || names.length != unfinished(jobs).length) continue;
      final tests = newest[testWorkflow];
      if (tests != null &&
          tests != run &&
          coveredByMain(
            run,
            jobs,
            tests: tests,
            testJobs: await github.jobs(tests['id'] as int),
          )) {
        covered[run] =
            'GitHub ${run['name']}: ${names.join(', ')} bekam keinen Rechner; '
            'zählt als bestanden, weil derselbe Commit auf main auch auf dem '
            'Mac grün war: ${tests['html_url']}';
      } else {
        idle[run] = names;
      }
    }
    problems = [
      for (final p in problems)
        if (!covered.keys.any((r) => p.contains('${r['html_url']}'))) p,
    ];
    // A run started again counts as going until its new attempt finished.
    final going = runs.any(
      (r) =>
          rerun.containsKey(r['id']) &&
          (r['status'] != 'completed' || r['run_attempt'] == rerun[r['id']]),
    );
    final again = [
      if (github.canRerun)
        for (final run in idle.keys)
          if (!rerun.containsKey(run['id'])) run,
    ];
    if (again.isEmpty && !going) {
      problems = [
        for (final p in problems)
          if (!idle.keys.any((r) => p.contains('${r['html_url']}'))) p,
        for (final MapEntry(key: run, value: names) in idle.entries)
          'GitHub ${run['name']}: ${names.join(', ')} bekam keinen Rechner '
              '(kein Fehler im Code) – neu starten: ${run['html_url']}'
              '${github.canRerun ? ' (schon einmal neu gestartet)' : ' (oder GITHUB_RERUN_TOKEN setzen)'}',
      ];
      break;
    }
    for (final run in again) {
      stdout.writeln(
        'GitHub ${run['name']}: ${idle[run]!.join(', ')} bekam keinen '
        'Rechner – neu gestartet',
      );
      await github.rerunFailed(run['id'] as int);
      rerun[run['id'] as int] = run['run_attempt'] as int? ?? 1;
    }
    if (DateTime.now().isAfter(deadline)) {
      problems.add('GitHub: nach ${wait.inMinutes} Minuten noch nicht fertig');
      break;
    }
    await Future<void>.delayed(const Duration(minutes: 1));
  }
  final gitea = await _get(
    Uri.parse('${env['GITEA_API']}/commits/$commit/status'),
    {'authorization': 'token ${env['GITEA_TOKEN']}'},
  );
  problems = [
    ...problems,
    ...checkGitea([
      for (final status in gitea['statuses'] as List? ?? const [])
        (status as Map).cast<String, Object?>(),
    ]),
  ];
  final what = '${args.single} (${commit.substring(0, 8)})';
  if (problems.isNotEmpty) {
    stderr.writeln('CI für $what:');
    for (final p in problems) {
      stderr.writeln('  $p');
    }
    exit(1);
  }
  covered.values.forEach(stdout.writeln);
  stdout.writeln(
    'CI für $what bestanden: Gitea ($giteaWorkflow), GitHub '
    '(${requiredWorkflows.map((w) => w.split('/').last).join(', ')})',
  );
}

Future<Map<String, Object?>> _get(Uri uri, Map<String, String> headers) =>
    _send('GET', uri, headers, ok: 200);

Future<Map<String, Object?>> _send(
  String method,
  Uri uri,
  Map<String, String> headers, {
  required int ok,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final request = await client.openUrl(method, uri);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(const Duration(minutes: 2));
    final text = await response
        .transform(utf8.decoder)
        .join()
        .timeout(const Duration(minutes: 2));
    if (response.statusCode != ok) {
      stderr.writeln('${uri.host} antwortet ${response.statusCode}');
      exit(69);
    }
    return text.isEmpty ? const {} : (jsonDecode(text) as Map).cast();
  } finally {
    client.close(force: true);
  }
}

class _GitHub {
  _GitHub(this._token, this._rerunToken);

  final String _token;
  final String? _rerunToken;

  bool get canRerun => (_rerunToken ?? '').isNotEmpty;

  Map<String, String> _headers(String token) => {
    'authorization': 'Bearer $token',
    'accept': 'application/vnd.github+json',
  };

  Future<List<Map<String, Object?>>> runs(String commit) async {
    final d = await _get(
      Uri.https('api.github.com', '/repos/$githubRepository/actions/runs', {
        'head_sha': commit,
        'per_page': '100',
      }),
      _headers(_token),
    );
    return [
      for (final run in d['workflow_runs'] as List? ?? const [])
        (run as Map).cast<String, Object?>(),
    ];
  }

  Future<List<Map<String, Object?>>> jobs(int run) async {
    final d = await _get(
      Uri.https(
        'api.github.com',
        '/repos/$githubRepository/actions/runs/$run/jobs',
        {'filter': 'latest', 'per_page': '100'},
      ),
      _headers(_token),
    );
    return [
      for (final job in d['jobs'] as List? ?? const [])
        (job as Map).cast<String, Object?>(),
    ];
  }

  Future<void> rerunFailed(int run) => _send(
    'POST',
    Uri.https(
      'api.github.com',
      '/repos/$githubRepository/actions/runs/$run/rerun-failed-jobs',
    ),
    _headers(_rerunToken!),
    ok: 201,
  );
}

const githubRepository = 'Dasevo-Digital/Famio';

const testWorkflow = '.github/workflows/ci.yml';
const appReleaseWorkflow = '.github/workflows/app-release.yml';

/// The GitHub workflows a release commit runs: tests (from the push to
/// main) and the build checks of the tag.
const requiredWorkflows = [
  testWorkflow,
  appReleaseWorkflow,
  '.github/workflows/server-release.yml',
];

/// The name of `.gitea/workflows/ci.yml`; its statuses are called
/// "Gitea CI / check (push)".
const giteaWorkflow = 'Gitea CI';

/// What stops the release, given the commit's runs (GitHub's JSON); the
/// newest run of each workflow counts (a manual rerun replaces a failed
/// one).
List<String> checkRuns(List<Map<String, Object?>> runs) {
  final newest = newestRuns(runs);
  final problems = <String>[];
  for (final path in requiredWorkflows) {
    final run = newest[path];
    if (run == null) {
      problems.add('GitHub $path: kein Lauf für diesen Commit');
    } else if (run['status'] != 'completed') {
      problems.add('GitHub ${run['name']}: läuft noch (${run['status']})');
    } else if (run['conclusion'] != 'success') {
      problems.add(
        'GitHub ${run['name']}: ${run['conclusion']} – ${run['html_url']}',
      );
    }
  }
  return problems;
}

/// The newest run of each required workflow, by its path. A rerun keeps
/// its run (and id) and only raises `run_attempt`.
Map<String, Map<String, Object?>> newestRuns(List<Map<String, Object?>> runs) {
  final newest = <String, Map<String, Object?>>{};
  for (final run in runs) {
    final path = run['path'] as String? ?? '';
    if (!requiredWorkflows.contains(path)) continue;
    final known = newest[path];
    if (known == null ||
        '${run['created_at']}'.compareTo('${known['created_at']}') > 0) {
      newest[path] = run;
    }
  }
  return newest;
}

/// The jobs of a run (GitHub's JSON) that did not pass.
List<Map<String, Object?>> unfinished(List<Map<String, Object?>> jobs) => [
  for (final job in jobs)
    if (job['conclusion'] != 'success' && job['conclusion'] != 'skipped') job,
];

/// The names of the jobs GitHub cancelled before any machine took them: no
/// runner, not a single step (2.0.32's macOS build, after 15 minutes).
List<String> withoutRunner(List<Map<String, Object?>> jobs) => [
  for (final job in unfinished(jobs))
    if (job['status'] == 'completed' &&
        job['conclusion'] == 'cancelled' &&
        '${job['runner_name'] ?? ''}'.isEmpty &&
        (job['steps'] as List? ?? const []).isEmpty)
      '${job['name']}',
];

/// Whether the tag's build check [run] passed but for its macOS build, which
/// GitHub gave no machine, while [tests], the run of the same commit on
/// main, passed completely with its own macOS job on a machine (#670).
///
/// Only that one job may be missing: a macOS build that ran and failed, or
/// any other job without a machine, still stops the release.
bool coveredByMain(
  Map<String, Object?> run,
  List<Map<String, Object?>> jobs, {
  required Map<String, Object?> tests,
  required List<Map<String, Object?>> testJobs,
}) {
  final open = unfinished(jobs);
  final idle = withoutRunner(jobs);
  return run['path'] == appReleaseWorkflow &&
      run['status'] == 'completed' &&
      open.length == 1 &&
      idle.length == 1 &&
      idle.single.startsWith('build (macos,') &&
      tests['path'] == testWorkflow &&
      run['head_sha'] != null &&
      tests['head_sha'] == run['head_sha'] &&
      tests['status'] == 'completed' &&
      tests['conclusion'] == 'success' &&
      testJobs.any(
        (job) =>
            '${job['name']}'.startsWith('native (apple,') &&
            job['conclusion'] == 'success' &&
            '${job['runner_name'] ?? ''}'.isNotEmpty,
      );
}

/// What stops the release, given the commit's statuses on Gitea (its
/// JSON, newest first per context): each job of [giteaWorkflow] passed.
List<String> checkGitea(List<Map<String, Object?>> statuses) {
  final ours = [
    for (final s in statuses)
      if ('${s['context']}'.startsWith('$giteaWorkflow /')) s,
  ];
  if (ours.isEmpty)
    return ['Gitea $giteaWorkflow: kein Lauf für diesen Commit'];
  return [
    for (final s in ours)
      if (s['status'] != 'success')
        'Gitea ${s['context']}: ${s['status']} – ${s['target_url']}',
  ];
}
