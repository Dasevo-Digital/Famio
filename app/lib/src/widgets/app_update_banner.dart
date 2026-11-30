import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../app_state.dart';
import '../data/app_update.dart';
import '../design/app_icons.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../environment.dart';
import '../l10n.dart';

/// What the start page says about this app's version: a package the
/// family's server offers (Android, Windows, Linux), or that the app is
/// older than the server and should be updated by hand.
typedef _VersionNotice = ({AppUpdateOffer? offer, String app, String server});

/// Start page: "Famio 2.1 ist da" when the family's server offers a newer
/// package for this app, otherwise "veraltet" when the app is older than
/// the server (older apps do not show everything others write). Asked once
/// per app start; "Später" hides it until the next.
class AppUpdateBanner extends StatefulWidget {
  const AppUpdateBanner({super.key});

  /// One request per app start (the start page rebuilds often).
  static Future<_VersionNotice?>? _cached;
  static var _later = false;

  @override
  State<AppUpdateBanner> createState() => _AppUpdateBannerState();
}

class _AppUpdateBannerState extends State<AppUpdateBanner> {
  Future<_VersionNotice?> _load() async {
    final api = AppScope.read(context).engine?.api;
    // The web app comes with the server and is never older.
    if (api == null || kIsWeb) return null;
    try {
      if (selfUpdatePlatform != null) {
        if (await availableUpdate(api) case final offer?) {
          return (offer: offer, app: '', server: offer.version);
        }
      }
      final app = (await PackageInfo.fromPlatform()).version;
      final server = (await api.health()).version;
      return compareVersions(app, server) < 0
          ? (offer: null, app: app, server: server)
          : null;
    } catch (_) {
      return null; // Offline or an older server: no banner.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (AppUpdateBanner._later) return const SizedBox.shrink();
    final c = FamioColors.of(context);
    return FutureBuilder<_VersionNotice?>(
      future: AppUpdateBanner._cached ??= _load(),
      builder: (context, snapshot) {
        final notice = snapshot.data;
        if (notice == null) return const SizedBox.shrink();
        final offer = notice.offer;
        final platform = offer == null
            ? selfUpdatePlatform
            : updatePlatformOf(offer) ?? selfUpdatePlatform;
        return Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: SoftCard(
            color: c.tint(FamioSection.settings),
            onTap: offer == null || platform == null
                ? null
                : () => showAppUpdateDialog(context, offer, platform),
            child: Row(
              children: [
                Icon(
                  offer == null
                      ? AppIcons.warningCircle
                      : AppIcons.cloudArrowDown,
                  color: c.strong(FamioSection.settings),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        offer == null
                            ? tr.appOutdatedTitle
                            : tr.appUpdateAvailable(offer.version),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(
                        offer == null
                            ? (AppEnv.appStoreOnIos
                                  ? tr.appOutdatedTextStore(
                                      notice.app,
                                      notice.server,
                                    )
                                  : tr.appOutdatedText(
                                      notice.app,
                                      notice.server,
                                    ))
                            : tr.appUpdateFromServer,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: tr.commonLater,
                  icon: const Icon(AppIcons.x),
                  onPressed: () =>
                      setState(() => AppUpdateBanner._later = true),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Downloads, checks and installs [offer], with progress.
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppUpdateOffer offer,
  AppPlatform platform,
) => showDialog<void>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _AppUpdateDialog(offer: offer, platform: platform),
);

class _AppUpdateDialog extends StatefulWidget {
  const _AppUpdateDialog({required this.offer, required this.platform});

  final AppUpdateOffer offer;
  final AppPlatform platform;

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

enum _Step { ready, allow, downloading, installing, failed }

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  var _step = _Step.ready;
  double? _progress;
  String? _error;

  Future<void> _start() async {
    if (!await canInstallUpdates()) {
      setState(() => _step = _Step.allow);
      return;
    }
    if (!mounted) return;
    final api = AppScope.read(context).engine!.api;
    setState(() {
      _step = _Step.downloading;
      _progress = null;
    });
    try {
      final file = await downloadUpdate(
        api,
        widget.offer,
        widget.platform,
        onProgress: (v) {
          if (mounted) setState(() => _progress = v.clamp(0, 1));
        },
      );
      if (!mounted) return;
      setState(() => _step = _Step.installing);
      await installUpdate(file, widget.platform);
      // Android shows its own confirmation; nothing more to do here.
      if (mounted) Navigator.pop(context);
    } on AppUpdateError catch (e) {
      _fail(e.message);
    } on ApiError catch (e) {
      _fail(e.message);
    } catch (e) {
      _fail(tr.appUpdateFailed('$e'));
    }
  }

  void _fail(String message) {
    if (mounted) {
      setState(() {
        _step = _Step.failed;
        _error = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final busy = _step == _Step.downloading || _step == _Step.installing;
    // Both Android packages install through Android's own dialog; only
    // Windows and Linux close and start again (GRU-158).
    final desktop =
        widget.platform == AppPlatform.windows ||
        widget.platform == AppPlatform.linux;
    return AlertDialog(
      title: Text(tr.appUpdateAvailable(widget.offer.version)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(switch (_step) {
            _Step.ready =>
              desktop ? tr.appUpdateRestartHint : tr.appUpdateAndroidHint,
            _Step.allow => tr.appUpdateAllowInstall,
            _Step.downloading => tr.appUpdateDownloading,
            _Step.installing => tr.appUpdateInstalling,
            _Step.failed => _error ?? '',
          }),
          if (busy) ...[
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _step == _Step.downloading ? _progress : null,
            ),
          ],
          if (_step == _Step.ready) ...[
            const SizedBox(height: 8),
            Text(
              tr.appUpdateSize(
                (widget.offer.size / (1024 * 1024)).toStringAsFixed(0),
              ),
              style: theme.textTheme.bodySmall,
            ),
          ],
        ],
      ),
      actions: [
        if (!busy)
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(tr.commonLater),
          ),
        if (_step == _Step.allow)
          FilledButton(
            onPressed: () async {
              await allowInstallingUpdates();
              if (mounted) setState(() => _step = _Step.ready);
            },
            child: Text(tr.appUpdateAllow),
          )
        else if (!busy)
          FilledButton(
            onPressed: _start,
            child: Text(
              _step == _Step.failed ? tr.commonRetry : tr.appUpdateNow,
            ),
          ),
      ],
    );
  }
}

/// Settings → "Nach Updates suchen" and the notice "Famio … ist da" (#622):
/// asks the family's server for this device's package and offers to install
/// it (Android, Windows, Linux); otherwise says whether Famio here is as
/// new as the server.
Future<void> checkForAppUpdate(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _UpdateCheckDialog(),
);

/// What the search found: a package to install, or the versions to compare
/// (no server version: not reachable).
typedef _Found = ({
  AppUpdateOffer? offer,
  AppPlatform? platform,
  String? app,
  String? server,
});

class _UpdateCheckDialog extends StatefulWidget {
  const _UpdateCheckDialog();

  @override
  State<_UpdateCheckDialog> createState() => _UpdateCheckDialogState();
}

class _UpdateCheckDialogState extends State<_UpdateCheckDialog> {
  late final Future<_Found> _found = _check();

  Future<_Found> _check() async {
    final api = AppScope.read(context).engine?.api;
    String? app;
    try {
      app = (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      // Unknown here: compared as nothing below.
    }
    _Found found({String? server, AppUpdateOffer? offer, AppPlatform? on}) =>
        (offer: offer, platform: on, app: app, server: server);
    if (api == null) return found();
    final String server;
    try {
      server = (await api.health()).version;
    } catch (_) {
      return found();
    }
    final own = selfUpdatePlatform;
    if (own != null) {
      try {
        final offer = await availableUpdate(api, appVersion: app);
        if (offer != null) {
          return found(
            server: server,
            offer: offer,
            on: updatePlatformOf(offer) ?? own,
          );
        }
      } catch (_) {
        // An older server without packages: compare the versions.
      }
    }
    return found(server: server);
  }

  Widget _answer(String title, String text) => AlertDialog(
    title: Text(title),
    content: Text(text),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: Text(tr.commonOk),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => FutureBuilder<_Found>(
    future: _found,
    builder: (context, snapshot) {
      final found = snapshot.data;
      if (found == null) {
        return AlertDialog(
          content: Row(
            children: [
              const SizedBox.square(
                dimension: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              ),
              const SizedBox(width: 16),
              Expanded(child: Text(tr.appUpdateChecking)),
            ],
          ),
        );
      }
      final (:offer, :platform, :app, :server) = found;
      if (offer != null && platform != null) {
        return _AppUpdateDialog(offer: offer, platform: platform);
      }
      if (server == null) {
        return _answer(
          tr.appUpdateCheckFailedTitle,
          tr.appUpdateServerUnreachable,
        );
      }
      if (app != null && compareVersions(app, server) < 0) {
        return _answer(
          tr.appOutdatedTitle,
          AppEnv.appStoreOnIos
              ? tr.appOutdatedTextStore(app, server)
              : tr.appOutdatedText(app, server),
        );
      }
      return _answer(
        tr.appUpToDateTitle,
        tr.appUpToDateText(app ?? '–', server),
      );
    },
  );
}
