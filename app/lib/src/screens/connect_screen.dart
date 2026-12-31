import 'dart:async';

import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'invite_screens.dart';
import 'device_pairing_screen.dart';
import '../design/app_icons.dart';

import '../app_state.dart';
import '../data/waiting_changes.dart';
import '../design/components.dart';
import '../design/palette.dart';
import '../widgets/famio_glyph.dart';
import '../widgets/trust_certificate.dart';
import '../environment.dart';
import '../widgets/password_reveal.dart';
import 'location/pause_dialog.dart';
import 'local_mode_screens.dart';
import 'security_screens.dart';
import '../l10n.dart';

/// Server address, then login – or the admin setup on a fresh server.
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final _formKey = GlobalKey<FormState>();
  final _url = TextEditingController();
  final _displayName = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();
  final _setupCode = TextEditingController();

  ResolvedServer? _resolved;
  ServerInfo? get _server => _resolved?.info;
  var _busy = false;
  String? _error;

  /// "Beenden" of the sharing without a session runs (see [_endSharing]).
  var _endingSharing = false;

  /// Shown below the form, e.g. to check which build is installed.
  late final Future<PackageInfo?> _app = PackageInfo.fromPlatform()
      .then<PackageInfo?>((info) => info)
      .catchError((Object _) => null);

  /// Web app: a challenge for "Mit Passkey anmelden", fetched ahead and
  /// renewed before it expires (5 minutes).
  Map<String, Object?>? _passkey;
  Timer? _passkeyRenewal;

  @override
  void initState() {
    super.initState();
    final state = AppScope.read(context);
    _url.text = state.serverUrl ?? '';
    _error = state.notice;
    // Changes kept for this account (#337): signing in with it sends them.
    if (state.waitingChanges case final waiting?) {
      _url.text = waiting.server;
      _username.text = waiting.username;
    }
    // Web app: the server is where the page came from.
    _resolved = state.webServer;
    if (state.webServer != null) {
      _loadPasskey();
      _passkeyRenewal = Timer.periodic(
        const Duration(minutes: 4),
        (_) => _loadPasskey(),
      );
    }
  }

  @override
  void dispose() {
    _passkeyRenewal?.cancel();
    for (final c in [_url, _displayName, _username, _password, _setupCode]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadPasskey() async {
    final server = _resolved;
    if (server == null || server.info.setupRequired) return;
    final options = await AppScope.read(context).passkeyLoginOptions(server);
    if (mounted) setState(() => _passkey = options);
  }

  Future<void> _signInPasskey() async {
    final options = _passkey;
    final server = _resolved;
    if (options == null || server == null) return;
    final state = AppScope.read(context);
    setState(() {
      _passkey = null; // A challenge works once.
      _busy = true;
      _error = null;
    });
    try {
      await state.signInPasskey(server, options);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = tr.passkeyFailed);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _loadPasskey();
      }
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    // The keyboard would cover the certificate dialog on small phones.
    FocusScope.of(context).unfocus();
    final state = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final resolved = _resolved;
      final server = resolved?.info;
      if (resolved == null || server == null) {
        final found = await state.resolveServer(
          _url.text,
          trust: (fingerprint) => confirmCertificate(context, fingerprint),
        );
        setState(() => _resolved = found);
      } else if (server.setupRequired) {
        await state.setupServer(
          resolved,
          displayName: _displayName.text,
          username: _username.text,
          password: _password.text,
          setupCode: server.setupCodeRequired ? _setupCode.text : null,
        );
      } else {
        try {
          await state.signIn(resolved, _username.text, _password.text);
        } on TwoFactorRequired catch (challenge) {
          await _secondFactor(resolved, challenge.challenge);
        }
      }
    } on ApiError catch (e) {
      setState(() => _error = e.message);
    } on FormatException {
      setState(() => _error = tr.settingsInvalidServerAddress);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for the authenticator code until it is right or cancelled.
  Future<void> _secondFactor(ResolvedServer server, String challenge) async {
    final state = AppScope.read(context);
    String? error;
    while (true) {
      if (!mounted) return;
      final code = await askTwoFactorCode(
        context,
        title: tr.securityTwoFactorSignIn,
        error: error,
      );
      if (code == null) return;
      try {
        await state.signInTwoFactor(server, challenge, code);
        return;
      } on ApiError catch (e) {
        // A new password login is needed once the challenge is used up.
        if (e.code != 'invalid_code') rethrow;
        error = e.message;
      }
    }
  }

  Future<void> _singleSignOn(ResolvedServer server, String label) async {
    final state = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await runSsoInBrowser(
        context,
        label: label,
        run: (open, cancelled) =>
            state.signInSso(server, open: open, cancelled: cancelled),
      );
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The kept changes go for good, after asking.
  Future<void> _discardWaiting() async {
    final state = AppScope.read(context);
    final waiting = state.waitingChanges;
    if (waiting == null) return;
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr.connectDiscardWaitingTitle),
        content: Text(tr.connectDiscardWaitingBody(waiting.count)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(tr.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              tr.connectDiscardWaiting,
              style: TextStyle(color: FamioColors.of(context).danger),
            ),
          ),
        ],
      ),
    );
    if (discard ?? false) await state.discardWaitingChanges();
  }

  /// "Ohne Server starten": at once with the data still here (#641), else
  /// the page that asks for a name.
  Future<void> _startLocal() async {
    final state = AppScope.read(context);
    if (!state.hasLocalData) {
      await Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const LocalStartScreen()));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await state.openLocalData();
    } catch (_) {
      if (mounted) setState(() => _error = tr.localNotOpened);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Beenden" for the sharing that went on without a session (#611).
  Future<void> _endSharing() async {
    setState(() {
      _endingSharing = true;
      _error = null;
    });
    try {
      await endSharingWithoutSession(context);
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _endingSharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = FamioColors.of(context);
    final state = AppScope.of(context);
    final server = _server;
    final setup = server?.setupRequired ?? false;
    final accent = c.strong(FamioSection.calendar);

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              c.tint(FamioSection.home),
              c.tint(FamioSection.kids),
              c.tint(FamioSection.calendar),
            ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SoftCard(
                padding: const EdgeInsets.fromLTRB(28, 32, 28, 28),
                child: Form(
                  key: _formKey,
                  child: AutofillGroup(
                    // Test accounts of "Famio Dev" stay out of the phone's
                    // password manager.
                    onDisposeAction: AppEnv.isDev
                        ? AutofillContextAction.cancel
                        : AutofillContextAction.commit,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Center(
                          child: Container(
                            width: 76,
                            height: 76,
                            decoration: BoxDecoration(
                              gradient: const LinearGradient(
                                colors: [Color(0xFFFFB38A), Color(0xFFF26B8F)],
                              ),
                              borderRadius: BorderRadius.circular(26),
                            ),
                            child: const FamioGlyph(size: 76),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          AppEnv.appName,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.displaySmall,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          server == null
                              ? tr.connectFamilyOrganizer
                              : setup
                              ? tr.connectNewServerCreateFirst
                              : tr.connectNiceHaveYouHere,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: c.inkSoft,
                          ),
                        ),
                        const SizedBox(height: 24),
                        if (state.webServer == null)
                          // A disabled field takes no taps, its icons
                          // neither: the pencil lies on top of it (GRU-002).
                          Stack(
                            alignment: Alignment.centerRight,
                            children: [
                              TextFormField(
                                controller: _url,
                                enabled: server == null && !_busy,
                                keyboardType: TextInputType.url,
                                autocorrect: false,
                                decoration: InputDecoration(
                                  labelText: tr.connectServerAddress,
                                  hintText: tr.settingsFamioExampleCom192,
                                  prefixIcon: const Icon(AppIcons.hardDrives),
                                  // Room for the pencil.
                                  suffixIcon: server == null
                                      ? null
                                      : const SizedBox.square(dimension: 48),
                                ),
                                validator: (v) => (v ?? '').trim().isEmpty
                                    ? tr.connectPleaseEnterAddress
                                    : null,
                                onFieldSubmitted: (_) => _submit(),
                              ),
                              if (server != null)
                                IconButton(
                                  icon: const Icon(
                                    AppIcons.pencilSimple,
                                    size: 18,
                                  ),
                                  tooltip: tr.connectChangeServer,
                                  onPressed: _busy
                                      ? null
                                      : () => setState(() => _resolved = null),
                                ),
                            ],
                          ),
                        if (_resolved case final resolved?
                            when state.webServer == null)
                          _ConnectionHint(resolved),
                        if (setup && server!.setupCodeRequired) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _setupCode,
                            enabled: !_busy,
                            autocorrect: false,
                            textCapitalization: TextCapitalization.characters,
                            decoration: InputDecoration(
                              labelText: tr.connectSetupCode,
                              helperText: tr.connectServerLogEG,
                              prefixIcon: Icon(AppIcons.key),
                            ),
                            validator: (v) => (v ?? '').trim().isEmpty
                                ? tr.connectEnterCodeServerLog
                                : null,
                          ),
                        ],
                        if (setup) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _displayName,
                            enabled: !_busy,
                            textCapitalization: TextCapitalization.words,
                            decoration: InputDecoration(
                              labelText: tr.inviteName2,
                              prefixIcon: Icon(AppIcons.smiley),
                            ),
                          ),
                        ],
                        if (server != null) ...[
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: _username,
                            enabled: !_busy,
                            autocorrect: false,
                            autofillHints: const [AutofillHints.username],
                            decoration: InputDecoration(
                              labelText: tr.commonUsername,
                              prefixIcon: Icon(AppIcons.user),
                            ),
                            validator: (v) => (v ?? '').trim().isEmpty
                                ? tr.connectPleaseEnterUsername
                                : null,
                          ),
                          const SizedBox(height: 12),
                          PasswordReveal(
                            builder: (_, obscure, toggle) => TextFormField(
                              controller: _password,
                              enabled: !_busy,
                              obscureText: obscure,
                              contextMenuBuilder: PasswordReveal.contextMenu,
                              autofillHints: [
                                setup
                                    ? AutofillHints.newPassword
                                    : AutofillHints.password,
                              ],
                              decoration: InputDecoration(
                                suffixIcon: toggle,
                                labelText: tr.commonPassword,
                                prefixIcon: Icon(AppIcons.lockKey),
                              ),
                              validator: (v) => setup && (v ?? '').length < 8
                                  ? tr.connectLeast8Characters
                                  : null,
                              onFieldSubmitted: (_) => _submit(),
                            ),
                          ),
                        ],
                        if (server == null) ...[
                          const SizedBox(height: 8),
                          TextButton.icon(
                            icon: const Icon(AppIcons.userPlus, size: 18),
                            label: Text(tr.inviteJoin),
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const JoinWithInviteScreen(),
                                    ),
                                  ),
                          ),
                          TextButton.icon(
                            icon: const Icon(AppIcons.qrCode, size: 18),
                            label: Text(tr.pairJoinTitle),
                            onPressed: _busy
                                ? null
                                : () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const JoinPairedDeviceScreen(),
                                    ),
                                  ),
                          ),
                          // Famio only on this device, in the apps (#635).
                          // Not while this phone still shares its location
                          // with a server (#611): that ends first, below.
                          if (!kIsWeb &&
                              state.webServer == null &&
                              !state.sharingWithoutSession)
                            TextButton.icon(
                              icon: const Icon(AppIcons.smartphone, size: 18),
                              label: Text(tr.localStartButton),
                              onPressed: _busy ? null : _startLocal,
                            ),
                        ],
                        if (_error != null) ...[
                          const SizedBox(height: 16),
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.errorContainer,
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Text(
                              _error!,
                              style: TextStyle(
                                color: theme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ),
                        ],
                        if (state.waitingChanges case final waiting?
                            when state.webServer == null)
                          _WaitingChangesNote(
                            waiting,
                            onDiscard: _busy ? null : _discardWaiting,
                          ),
                        // Before signing in to a server: what Famio without
                        // one left here, or should have (#641).
                        if (!state.sharingWithoutSession &&
                            (state.hasLocalData || state.localDataMissing))
                          LocalDataNote(busy: _busy),
                        if (state.sharingWithoutSession &&
                            state.webServer == null)
                          _StillSharingNote(
                            onEnd: _busy || _endingSharing ? null : _endSharing,
                          ),
                        const SizedBox(height: 24),
                        _busy
                            ? const Center(child: CircularProgressIndicator())
                            : ColorButton(
                                label: server == null
                                    ? tr.commonConnect
                                    : (setup
                                          ? tr.connectCreateAccount
                                          : tr.commonSignIn),
                                color: accent,
                                onPressed: _submit,
                              ),
                        if (_passkey != null && !setup && !_busy) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            icon: const Icon(AppIcons.fingerprint, size: 18),
                            label: Text(tr.passkeySignIn),
                            onPressed: _signInPasskey,
                          ),
                        ],
                        if (server?.singleSignOn case final label?
                            when !setup && !_busy) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            icon: const Icon(AppIcons.logIn, size: 18),
                            label: Text(tr.commonSignInWith(label)),
                            onPressed: () => _singleSignOn(_resolved!, label),
                          ),
                        ],
                        if (server != null && !setup) ...[
                          const SizedBox(height: 16),
                          Text(
                            state.panelMode == 'client'
                                ? tr.connectSignFamioAccountHome
                                : tr.connectHomeAssistantOpenFamio,
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 20),
                        _VersionLine(app: _app, server: server),
                        Center(
                          child: TextButton(
                            onPressed: () => launchUrl(
                              Uri.parse(AppEnv.privacyUrlFor(appLanguage)),
                              mode: LaunchMode.externalApplication,
                            ),
                            child: Text(tr.settingsPrivacy),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Changes a session that ended elsewhere could not send (#337).
class _WaitingChangesNote extends StatelessWidget {
  const _WaitingChangesNote(this.waiting, {required this.onDiscard});

  final WaitingChanges waiting;
  final VoidCallback? onDiscard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr.connectWaitingChanges(waiting.count),
            style: TextStyle(color: theme.colorScheme.onSecondaryContainer),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: OnTint(
              color: theme.colorScheme.secondaryContainer,
              child: TextButton(
                onPressed: onDiscard,
                child: Text(tr.connectDiscardWaiting),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// This phone still shares its location although its session ended
/// elsewhere (#611): ending it takes the parents' code here as well.
class _StillSharingNote extends StatelessWidget {
  const _StillSharingNote({required this.onEnd});

  final VoidCallback? onEnd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                AppIcons.mapPin,
                size: 20,
                color: theme.colorScheme.onSecondaryContainer,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  tr.connectPhoneStillShares,
                  style: TextStyle(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: OnTint(
              color: theme.colorScheme.secondaryContainer,
              child: TextButton(onPressed: onEnd, child: Text(tr.commonEnd2)),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Famio 1.0.1 (36) · Server 1.0.1" – the server part once it is known.
class _VersionLine extends StatelessWidget {
  const _VersionLine({required this.app, required this.server});

  final Future<PackageInfo?> app;
  final ServerInfo? server;

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: app,
    builder: (context, snapshot) {
      final info = snapshot.data;
      final parts = [
        if (info != null)
          '${AppEnv.appName} ${info.version}'
              '${info.buildNumber.isEmpty ? '' : ' (${info.buildNumber})'}',
        if (server case final s?) tr.settingsServerVersion(s.version),
      ];
      if (parts.isEmpty) return const SizedBox.shrink();
      return Text(
        parts.join(' · '),
        textAlign: TextAlign.center,
        style: Theme.of(
          context,
        ).textTheme.bodySmall?.copyWith(color: FamioColors.of(context).inkSoft),
      );
    },
  );
}

/// Tells how the chosen server connection is protected.
class _ConnectionHint extends StatelessWidget {
  const _ConnectionHint(this.server);

  final ResolvedServer server;

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final encrypted =
        FamioApiClient.transportSecurity(Uri.parse(server.url)) ==
        TransportSecurity.encrypted;
    final text = encrypted
        ? (server.pin == null
              ? tr.connectConnectedSecurely
              : tr.connectConnectedSecurelyCertificateConfirmed)
        : tr.connectUnencryptedHomeNetworkServer;
    return Padding(
      padding: const EdgeInsets.only(top: 8, left: 4),
      child: Row(
        children: [
          Icon(
            encrypted ? AppIcons.lock : AppIcons.warningCircle,
            size: 16,
            color: encrypted
                ? c.strong(FamioSection.tasks)
                : c.strong(FamioSection.home),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall),
          ),
        ],
      ),
    );
  }
}
