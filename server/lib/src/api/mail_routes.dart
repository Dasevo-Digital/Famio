part of '../api.dart';

/// Server administration → E-mail inbox: the family's mailbox whose mails
/// of approved senders land in the inbox (see [MailInbox]).
extension _MailRoutes on FamioApi {
  MailInbox get _mail =>
      mailInbox ?? (throw ApiException(404, 'not_found', t('Nicht verfügbar')));

  /// The mailbox without its password, and the last check.
  Response _adminMail(Request request) {
    _admin(request);
    return _json(_mail.info());
  }

  Future<Response> _adminSaveMail(Request request) async {
    final admin = _admin(request);
    final info = await _mail.configure(await _body(request));
    _audit(admin, 'hat den E-Mail-Eingang gespeichert');
    return _json(info);
  }

  Future<Response> _adminDeleteMail(Request request) async {
    final admin = _admin(request);
    final info = await _mail.configure(null);
    _audit(admin, 'hat den E-Mail-Eingang entfernt');
    return _json(info);
  }

  /// Checks the mailbox now (also to test it, and after refused logins)
  /// and answers with the result, or with "running" after
  /// [MailInbox.checkWait].
  Future<Response> _adminCheckMail(Request request) async {
    _admin(request);
    await _mail.checkNow();
    return _json(_mail.info());
  }
}
