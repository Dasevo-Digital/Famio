part of '../api.dart';

/// Care access for a period (#316), see [CareAccess]: admins set it up like
/// an invitation, extend or end it; the carer's app asks for its sheet.
extension _CareRoutes on FamioApi {
  CareAccess get _care =>
      care ??
      (throw ApiException(404, 'not_found', t('Betreuung nicht verfügbar')));

  /// Who sets up or extends a care access: an adult admin, not an admin
  /// with a child's account – it shares the children's health data.
  FamilyMember _careAdmin(Request request) {
    final admin = _admin(request);
    if (admin.role != MemberRole.adult) {
      throw ApiException(
        403,
        'forbidden',
        t('Nur Erwachsene können eine Betreuung einrichten'),
      );
    }
    return admin;
  }

  /// A new care access: an invitation whose newcomer joins as a guest
  /// limited to what the body shares (see [CareAccess.parse]).
  Future<Response> _createCare(Request request) async {
    _careAdmin(request);
    final body = await _body(request);
    // Still an adult admin once the body is there.
    final admin = _careAdmin(request);
    final scope = _care.parse(body, admin: admin, now: DateTime.now());
    final hours = (body['hours'] as num?)?.toInt() ?? 48;
    final (invite, code) = _invites.create(
      role: MemberRole.guest,
      displayName: body['displayName'] as String? ?? '',
      relation: body['relation'] as String?,
      createdBy: admin.id,
      valid: Duration(hours: hours.clamp(1, 24 * 14)),
      care: scope,
    );
    _audit(
      admin,
      'hat einen Betreuungszugang bis ${scope.until.toUtc().toIso8601String()}'
      ' eingerichtet${scope.emergency ? ' (mit Notfallinfos)' : ''}'
      '${scope.medicationIds.isEmpty ? '' : ' (mit Medikamentenplänen)'}',
    );
    hub.notifyMembersChanged();
    return _json({
      ...invite.toJson(),
      'code': code,
      'care': scope.toJson(),
    }, status: 201);
  }

  Response _careAccesses(Request request) {
    _admin(request);
    return _json({
      'care': [for (final c in _care.all()) c.toJson()],
    });
  }

  /// Another end: earlier or later, within the limits.
  Future<Response> _updateCare(Request request, String id) async {
    _careAdmin(request);
    final body = await _body(request);
    final admin = _careAdmin(request);
    final until = switch (body['until']) {
      final String text => DateTime.tryParse(text),
      _ => null,
    };
    if (until == null) {
      throw ApiException.badRequest(
        'invalid_period',
        t('Bitte angeben, bis wann die Betreuung geht'),
      );
    }
    final scope = _care.setUntil(id, until);
    _audit(
      admin,
      'hat den Betreuungszugang von ${_who(accounts.byId(id))} bis '
      '${scope.until.toUtc().toIso8601String()} geändert',
    );
    hub.notifyMembersChanged();
    return _json(CareAccessInfo(memberId: id, scope: scope).toJson());
  }

  /// Ends a care access now: the account goes.
  Response _endCareNow(Request request, String id) {
    final admin = _admin(request);
    if (!_care.isActive(id)) {
      throw ApiException(
        404,
        'not_found',
        t('Diesen Betreuungszugang gibt es nicht'),
      );
    }
    endCare(id, by: admin);
    return _json({'ok': true});
  }

  /// What the signed-in carer sees (see [CareAccess.sheet]).
  Response _careSheet(Request request) {
    final member = _auth(request);
    if (!(care?.isActive(member.id) ?? false)) {
      throw ApiException(
        404,
        'not_found',
        t('Diesen Betreuungszugang gibt es nicht'),
      );
    }
    return _json(_care.sheet(member.id, location: location).toJson());
  }
}
