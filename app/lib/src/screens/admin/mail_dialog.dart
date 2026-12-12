part of '../admin_screens.dart';

/// Admins set up the family's e-mail inbox: a mailbox the server checks,
/// and the senders whose mails land in the inbox, each in the name of a
/// member (see `MailInbox` on the server). The password is only sent, never
/// shown: the server answers with `passwordSet`.
Future<void> showMailInboxDialog(BuildContext context) => showDialog<void>(
  context: context,
  builder: (_) => const _MailInboxDialog(),
);

/// An approved sender being edited.
class _SenderRow {
  _SenderRow(String address, this.memberId)
    : address = TextEditingController(text: address);

  final TextEditingController address;
  String? memberId;
}

class _MailInboxDialog extends StatefulWidget {
  const _MailInboxDialog();

  @override
  State<_MailInboxDialog> createState() => _MailInboxDialogState();
}

class _MailInboxDialogState extends State<_MailInboxDialog> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '993');
  final _username = TextEditingController();
  final _password = TextEditingController();
  // l10n: Name des Posteingangs auf jedem Mailserver
  final _folder = TextEditingController(text: 'INBOX');
  final _address = TextEditingController();
  final _authserv = TextEditingController();
  final _senders = <_SenderRow>[];
  var _security = 'tls';
  var _enabled = true;
  Map<String, Object?> _info = const {};
  String? _error;
  var _loading = true;
  var _busy = false;

  FamioApiClient get _api => AppScope.read(context).engine!.api;
  bool get _configured => _info['configured'] == true;

  @override
  void initState() {
    super.initState();
    _run(_api.mailInbox, loading: true);
  }

  @override
  void dispose() {
    for (final c in [
      _host,
      _port,
      _username,
      _password,
      _folder,
      _address,
      _authserv,
    ]) {
      c.dispose();
    }
    for (final s in _senders) {
      s.address.dispose();
    }
    super.dispose();
  }

  void _apply(Map<String, Object?> json) {
    _info = json;
    _password.clear();
    if (!_configured) return;
    _enabled = json['enabled'] as bool? ?? true;
    _host.text = json['host'] as String? ?? '';
    _port.text = '${json['port'] ?? 993}';
    _security = json['security'] == 'starttls' ? 'starttls' : 'tls';
    _username.text = json['username'] as String? ?? '';
    // l10n: Name des Posteingangs auf jedem Mailserver
    _folder.text = json['folder'] as String? ?? 'INBOX';
    _address.text = json['address'] as String? ?? '';
    _authserv.text = json['authservId'] as String? ?? '';
    for (final s in _senders) {
      s.address.dispose();
    }
    _senders
      ..clear()
      ..addAll([
        for (final s in json['senders'] as List? ?? const [])
          if (s is Map) _SenderRow('${s['address'] ?? ''}', '${s['memberId']}'),
      ]);
  }

  Future<bool> _run(
    Future<Map<String, Object?>> Function() call, {
    bool loading = false,
  }) async {
    setState(() {
      _busy = !loading;
      _error = null;
    });
    try {
      final json = await call();
      if (mounted) setState(() => _apply(json));
      return true;
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e.message);
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _loading = false;
        });
      }
    }
  }

  Future<void> _save() async {
    final ok = await _run(
      () => _api.saveMailInbox(
        enabled: _enabled,
        host: _host.text.trim(),
        port: int.tryParse(_port.text.trim()) ?? 0,
        security: _security,
        username: _username.text.trim(),
        password: _password.text,
        folder: _folder.text.trim(),
        address: _address.text.trim(),
        authservId: _authserv.text.trim(),
        senders: [
          for (final s in _senders)
            if (s.address.text.trim().isNotEmpty)
              {'address': s.address.text.trim(), 'memberId': s.memberId ?? ''},
        ],
      ),
    );
    if (!ok || !mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(tr.adminMailSaved)));
    // The server checks right after saving: wait for what it found.
    if (_enabled) await _run(_api.checkMailInbox);
  }

  Future<void> _remove() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(tr.adminMailRemove),
        content: Text(tr.adminMailRemoveText),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(d, false),
            child: Text(tr.commonCancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(tr.commonRemove),
          ),
        ],
      ),
    );
    if (ok == true && mounted) await _run(_api.deleteMailInbox);
  }

  /// Changing the encryption moves a usual port along.
  void _setSecurity(String security) => setState(() {
    if (security == 'starttls' && _port.text.trim() == '993') {
      _port.text = '143';
    } else if (security == 'tls' && _port.text.trim() == '143') {
      _port.text = '993';
    }
    _security = security;
  });

  List<String> get _status {
    if (!_configured) return const [];
    final lastRun = DateTime.tryParse('${_info['lastRun'] ?? ''}');
    final unknown = (_info['unknown'] as num?)?.toInt() ?? 0;
    final unverified = (_info['unverified'] as num?)?.toInt() ?? 0;
    final waiting = (_info['waiting'] as num?)?.toInt() ?? 0;
    final failed = (_info['failed'] as num?)?.toInt() ?? 0;
    final unreadable = (_info['unreadable'] as num?)?.toInt() ?? 0;
    return [
      if (_info['running'] == true)
        tr.adminMailChecking
      else if (lastRun == null)
        tr.adminMailNotChecked
      else
        tr.adminMailStatus(
          (_info['imported'] as num?)?.toInt() ?? 0,
          DateFormat.yMd(appLanguage).add_jm().format(lastRun.toLocal()),
        ),
      if (unknown > 0) tr.adminMailUnknown(unknown),
      if (waiting > 0) tr.adminMailWaiting(waiting),
      if (unverified > 0) tr.adminMailUnverified(unverified),
      if (unreadable > 0) tr.adminMailUnreadable(unreadable),
      if (failed > 0) tr.adminMailFailed(failed),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final c = FamioColors.of(context);
    final engine = AppScope.read(context).engine!;
    // Guests and service accounts cannot file into the inbox.
    final members = [
      for (final m in engine.members)
        if (m.isAdult || m.isChild) m,
    ];
    final lastError = _info['lastError'] as String?;
    final status = _status;
    return AlertDialog(
      title: Text(tr.adminMail),
      content: SizedBox(
        width: 520,
        child: _loading
            ? const SizedBox(
                height: 120,
                child: Center(child: CircularProgressIndicator()),
              )
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(tr.adminMailIntro, style: TextStyle(color: c.inkSoft)),
                    if (status.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        status.first,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      for (final line in status.skip(1)) ...[
                        const SizedBox(height: 4),
                        Text(line, style: TextStyle(color: c.inkSoft)),
                      ],
                    ],
                    if (lastError != null && lastError.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        localizeServerText(lastError),
                        style: TextStyle(color: c.danger),
                      ),
                    ],
                    if (_configured)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(tr.adminMailEnabled),
                        value: _enabled,
                        onChanged: _busy
                            ? null
                            : (on) => setState(() => _enabled = on),
                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _host,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: InputDecoration(labelText: tr.adminMailHost),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _security,
                      isExpanded: true,
                      decoration: InputDecoration(
                        labelText: tr.adminMailSecurity,
                      ),
                      items: [
                        DropdownMenuItem(
                          value: 'tls',
                          child: Text(tr.adminMailTls),
                        ),
                        DropdownMenuItem(
                          value: 'starttls',
                          child: Text(tr.adminMailStartTls),
                        ),
                      ],
                      onChanged: (s) => _setSecurity(s ?? 'tls'),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _port,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(labelText: tr.adminMailPort),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _username,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: tr.adminMailUsername,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _password,
                      obscureText: true,
                      autocorrect: false,
                      enableSuggestions: false,
                      decoration: InputDecoration(
                        labelText: tr.adminMailPassword,
                        helperText: _info['passwordSet'] == true
                            ? tr.adminMailPasswordKept
                            : tr.adminMailPasswordHint,
                        helperMaxLines: 3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _folder,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: tr.adminMailFolder,
                      ),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: _address,
                      keyboardType: TextInputType.emailAddress,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: tr.adminMailAddress,
                        helperText: tr.adminMailAddressHint,
                        helperMaxLines: 3,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._authservField(c),
                    const SizedBox(height: 16),
                    Text(
                      tr.adminMailSenders,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      tr.adminMailSendersHint,
                      style: TextStyle(color: c.inkSoft),
                    ),
                    if (_senders.isEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        tr.adminMailNoSenders,
                        style: TextStyle(color: c.inkSoft),
                      ),
                    ],
                    for (final sender in _senders)
                      KeyedSubtree(
                        key: ObjectKey(sender),
                        child: _senderRow(sender, members),
                      ),
                    Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton.icon(
                        icon: const Icon(AppIcons.plus),
                        label: Text(tr.adminMailAddSender),
                        onPressed: _busy
                            ? null
                            : () => setState(
                                () => _senders.add(
                                  _SenderRow(
                                    '',
                                    members.length == 1
                                        ? members.single.id
                                        : null,
                                  ),
                                ),
                              ),
                      ),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: 12),
                      Text(error, style: TextStyle(color: c.danger)),
                    ],
                  ],
                ),
              ),
      ),
      actions: [
        if (_configured) ...[
          TextButton(
            onPressed: _busy ? null : _remove,
            child: Text(tr.adminMailRemove),
          ),
          TextButton(
            onPressed: _busy ? null : () => _run(_api.checkMailInbox),
            child: Text(tr.adminMailCheckNow),
          ),
        ],
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(tr.commonClose),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(_configured ? tr.commonSave : tr.adminMailConnect),
        ),
      ],
    );
  }

  /// The mail server whose sender checks count: the one that confirmed
  /// several of the last mails of approved senders can be taken over with a
  /// tap, with a word on when to; a hint while it is empty.
  List<Widget> _authservField(FamioColors c) {
    final seen = '${_info['seenAuthservId'] ?? ''}';
    final seenCount = (_info['seenAuthservCount'] as num?)?.toInt() ?? 0;
    final entered = _authserv.text.trim().toLowerCase();
    return [
      TextField(
        controller: _authserv,
        keyboardType: TextInputType.url,
        autocorrect: false,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: tr.adminMailAuthserv,
          helperText: tr.adminMailAuthservHint,
          helperMaxLines: 4,
        ),
      ),
      if (seen.isNotEmpty && seen != entered) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                tr.adminMailAuthservSeen(seen, seenCount),
                style: TextStyle(color: c.inkSoft),
              ),
            ),
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _authserv.text = seen),
              child: Text(tr.adminMailAuthservTake),
            ),
          ],
        ),
        // The name comes from the mails: it is only the provider's own
        // when the provider stamps every mail (#626).
        Text(tr.adminMailAuthservSeenHint, style: TextStyle(color: c.inkSoft)),
      ],
      if (_configured && entered.isEmpty) ...[
        const SizedBox(height: 4),
        Text(tr.adminMailAuthservMissing, style: TextStyle(color: c.inkSoft)),
      ],
    ];
  }

  /// One approved sender: address, then the member it files for.
  Widget _senderRow(_SenderRow sender, List<FamilyMember> members) {
    final known = members.any((m) => m.id == sender.memberId);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: sender.address,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(
              labelText: tr.adminMailSenderAddress,
              suffixIcon: IconButton(
                tooltip: tr.adminMailRemoveSender,
                icon: const Icon(AppIcons.trash),
                onPressed: _busy
                    ? null
                    : () {
                        setState(() => _senders.remove(sender));
                        // After the field that uses it is gone.
                        WidgetsBinding.instance.addPostFrameCallback(
                          (_) => sender.address.dispose(),
                        );
                      },
              ),
            ),
          ),
          const SizedBox(height: 4),
          DropdownButtonFormField<String>(
            initialValue: known ? sender.memberId : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: tr.adminMailSenderMember),
            items: [
              for (final m in members)
                DropdownMenuItem(
                  value: m.id,
                  child: Text(m.name, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (id) => setState(() => sender.memberId = id),
          ),
        ],
      ),
    );
  }
}
