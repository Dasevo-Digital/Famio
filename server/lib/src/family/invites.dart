import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';

import '../accounts.dart';
import '../api_exception.dart';
import '../database.dart';
import '../i18n.dart';

/// An open invitation: whoever has the code becomes a member with [role]
/// and chooses their own username and password. Only a hash of the code
/// is stored.
class Invite {
  const Invite({
    required this.id,
    required this.role,
    required this.displayName,
    required this.expiresAt,
    this.createdBy,
    this.care,
    this.relation,
  });

  final String id;
  final MemberRole role;

  /// Suggested name (the newcomer may change it).
  final String displayName;
  final DateTime expiresAt;
  final String? createdBy;

  /// For a care access (#316): what whoever redeems it gets to see, until
  /// when. They join as a guest limited to it.
  final CareScope? care;

  /// How the family calls the newcomer („Oma“), see
  /// [FamilyMember.relation].
  final String? relation;

  Map<String, Object?> toJson() => {
    'id': id,
    'role': role.name,
    'displayName': displayName,
    'expiresAt': expiresAt.toUtc().toIso8601String(),
    'relation': ?relation,
    'careUntil': ?care?.until.toUtc().toIso8601String(),
  };
}

/// Invitations instead of passwords handed over: an admin creates one, the
/// app shows it as a QR code or text, the newcomer redeems it once.
class Invites {
  Invites(this._db, this.accounts);

  final Database _db;
  final Accounts accounts;
  final _random = Random.secure();

  static const validFor = Duration(hours: 48);

  /// No 0/O and 1/I/L: easy to read out and type.
  static const _alphabet = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';

  static String normalize(String code) =>
      code.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static String _hash(String code) =>
      sha256.convert(utf8.encode(normalize(code))).toString();

  Invite _invite(Row row) => Invite(
    id: row['id'] as String,
    role: MemberRole.parse(row['role']),
    displayName: row['display_name'] as String,
    expiresAt: DateTime.fromMillisecondsSinceEpoch(row['expires_at'] as int),
    createdBy: row['created_by'] as String?,
    care: switch (row['care']) {
      final String json => CareScope.fromJson((jsonDecode(json) as Map).cast()),
      _ => null,
    },
    relation: row['relation'] as String?,
  );

  /// A new invitation and its code ("ABCD-EFGH"), shown once.
  /// With [care] the newcomer joins as a guest limited to it (#316); the
  /// invitation ends with the care access at the latest.
  (Invite, String) create({
    required MemberRole role,
    required String createdBy,
    String displayName = '',
    Duration valid = validFor,
    CareScope? care,
    String? relation,
  }) {
    if (care != null) role = MemberRole.guest;
    displayName = Accounts.checkDisplayName(displayName);
    if (role == MemberRole.service) {
      throw ApiException.badRequest(
        'invalid_role',
        t('Dienstkonten legt ein Admin direkt an'),
      );
    }
    final raw = String.fromCharCodes([
      for (var i = 0; i < 8; i++)
        _alphabet.codeUnitAt(_random.nextInt(_alphabet.length)),
    ]);
    final code = '${raw.substring(0, 4)}-${raw.substring(4)}';
    final now = DateTime.now();
    var expires = now.add(valid);
    if (care != null && care.until.isBefore(expires)) expires = care.until;
    final invite = Invite(
      id: newId(),
      role: role,
      displayName: displayName,
      expiresAt: expires,
      createdBy: createdBy,
      care: care,
      relation: FamilyMember.cleanRelation(relation),
    );
    _db.execute(
      'INSERT INTO invites (id, code_hash, role, display_name, created_by,'
      ' created_at, expires_at, care, relation)'
      ' VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
      [
        invite.id,
        _hash(code),
        role.name,
        invite.displayName,
        createdBy,
        now.millisecondsSinceEpoch,
        invite.expiresAt.millisecondsSinceEpoch,
        care == null ? null : jsonEncode(care.toJson()),
        invite.relation,
      ],
    );
    return (invite, code);
  }

  /// Open (unused, not expired) invitations, newest first.
  List<Invite> open() => [
    for (final row in _db.select(
      'SELECT * FROM invites WHERE used_at IS NULL AND expires_at > ?'
      ' ORDER BY created_at DESC',
      [DateTime.now().millisecondsSinceEpoch],
    ))
      _invite(row),
  ];

  /// Forgets invitations that expired or were used more than 30 days ago.
  void collectGarbage() {
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .millisecondsSinceEpoch;
    _db.execute('DELETE FROM invites WHERE expires_at < ?1 OR used_at < ?1', [
      cutoff,
    ]);
  }

  void revoke(String id) =>
      _db.execute('DELETE FROM invites WHERE id = ? AND used_at IS NULL', [id]);

  /// Withdraws what [memberId] invited to and nobody has used yet: when they
  /// are no longer an admin (or no longer there), neither are their codes.
  void revokeBy(String memberId) => _db.execute(
    'DELETE FROM invites WHERE created_by = ? AND used_at IS NULL',
    [memberId],
  );

  /// The open invitation for [code], or null. It counts only as long as
  /// whoever made it is still an admin.
  Invite? find(String code) {
    final row = _db.select(
      'SELECT * FROM invites WHERE code_hash = ? AND used_at IS NULL'
      ' AND expires_at > ?',
      [_hash(code), DateTime.now().millisecondsSinceEpoch],
    ).firstOrNull;
    if (row == null) return null;
    final invite = _invite(row);
    final by = invite.createdBy;
    if (by != null && accounts.byId(by)?.isAdmin != true) return null;
    return invite;
  }

  /// Creates the member for [code]; the invitation is used up. A care
  /// access starts in the same transaction ([startCare]): its guest never
  /// exists without the limits.
  Future<FamilyMember> redeem(
    String code, {
    required String username,
    required String displayName,
    required String password,
    void Function(FamilyMember member, Invite invite)? startCare,
  }) async {
    final invite = find(code);
    if (invite == null) {
      throw ApiException(
        404,
        'invalid_invite',
        t('Diese Einladung gibt es nicht oder sie ist abgelaufen.'),
      );
    }
    // Checked before anything is stored: a weak password keeps the code.
    final hash = await accounts.hashPassword(
      password,
      personal: [username, displayName, invite.displayName],
    );
    // An invitation from before the limit may hold a longer name: cut, not
    // refused – the newcomer did not choose it.
    final name = displayName.trim().isEmpty
        ? Accounts.cutDisplayName(invite.displayName)
        : displayName.trim();
    _db.execute('BEGIN');
    try {
      // Used up first: two phones with the same code cannot both join.
      _db.execute(
        'UPDATE invites SET used_at = ? WHERE id = ? AND used_at IS NULL',
        [DateTime.now().millisecondsSinceEpoch, invite.id],
      );
      if (_db.updatedRows == 0) {
        throw ApiException(
          404,
          'invalid_invite',
          t('Diese Einladung wurde gerade schon benutzt.'),
        );
      }
      var member = accounts.create(
        username: username,
        displayName: name.isEmpty ? username : name,
        passwordHash: hash,
        role: invite.care == null ? invite.role : MemberRole.guest,
      );
      if (invite.relation != null) {
        member = accounts.update(member.id, relation: invite.relation);
      }
      if (invite.care != null) {
        if (startCare == null) {
          throw StateError('care invitation without care access');
        }
        startCare(member, invite);
      }
      _db.execute('UPDATE invites SET used_by = ? WHERE id = ?', [
        member.id,
        invite.id,
      ]);
      _db.execute('COMMIT');
      return accounts.byId(member.id) ?? member;
    } catch (_) {
      rollBack(_db);
      rethrow;
    }
  }
}
