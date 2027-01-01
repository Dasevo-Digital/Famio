import 'package:sqlite3/sqlite3.dart';

import 'crypto/encrypted_db.dart';

/// Schema migrations, applied in order. Never edit an existing entry;
/// append a new one instead.
const _migrations = [
  '''
  CREATE TABLE users (
    id TEXT PRIMARY KEY,
    username TEXT NOT NULL UNIQUE COLLATE NOCASE,
    display_name TEXT NOT NULL,
    password_hash TEXT,
    is_admin INTEGER NOT NULL DEFAULT 0,
    color INTEGER,
    ha_user_id TEXT UNIQUE,
    created_at INTEGER NOT NULL
  );
  CREATE TABLE sessions (
    token_hash TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device TEXT,
    created_at INTEGER NOT NULL,
    last_seen INTEGER NOT NULL
  );
  CREATE TABLE records (
    collection TEXT NOT NULL,
    id TEXT NOT NULL,
    data TEXT NOT NULL,
    deleted INTEGER NOT NULL DEFAULT 0,
    updated_at INTEGER NOT NULL,
    updated_by TEXT,
    rev INTEGER NOT NULL UNIQUE,
    PRIMARY KEY (collection, id)
  );
  ''',
  '''
  CREATE TABLE calendar_feeds (
    id TEXT PRIMARY KEY,
    token TEXT NOT NULL UNIQUE,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    scope TEXT NOT NULL,
    created_at INTEGER NOT NULL
  );
  ''',
  '''
  ALTER TABLE records ADD COLUMN visible_to TEXT;
  CREATE INDEX records_rev ON records(rev);
  -- Members who lost access to a record; they get a tombstone at [rev].
  CREATE TABLE revocations (
    member_id TEXT NOT NULL,
    collection TEXT NOT NULL,
    id TEXT NOT NULL,
    rev INTEGER NOT NULL,
    PRIMARY KEY (member_id, collection, id)
  );
  CREATE TABLE files (
    id TEXT PRIMARY KEY,
    owner TEXT NOT NULL,
    name TEXT NOT NULL,
    mime TEXT NOT NULL,
    size INTEGER NOT NULL,
    created_at INTEGER NOT NULL
  );
  ''',
  '''
  -- Server settings changed by admins in the app; override env defaults.
  CREATE TABLE settings (
    key TEXT PRIMARY KEY,
    value TEXT NOT NULL
  );
  ''',
  '''
  ALTER TABLE calendar_feeds ADD COLUMN hide_details INTEGER NOT NULL DEFAULT 0;
  ''',
  '''
  -- Passwords for calendar apps connecting via CalDAV, one per device.
  CREATE TABLE app_passwords (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    secret_hash TEXT NOT NULL UNIQUE,
    include_confidential INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    last_used INTEGER
  );
  -- Two-way sync with calendars on other CalDAV servers (iCloud …).
  CREATE TABLE caldav_accounts (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    server_url TEXT NOT NULL,
    username TEXT NOT NULL,
    password TEXT NOT NULL,
    calendar_url TEXT NOT NULL,
    calendar_name TEXT NOT NULL,
    only_mine INTEGER NOT NULL DEFAULT 0,
    private_import INTEGER NOT NULL DEFAULT 0,
    ctag TEXT,
    last_sync INTEGER,
    last_error TEXT,
    created_at INTEGER NOT NULL
  );
  -- Which remote resource belongs to which Famio event.
  CREATE TABLE caldav_links (
    account_id TEXT NOT NULL REFERENCES caldav_accounts(id) ON DELETE CASCADE,
    href TEXT NOT NULL,
    event_id TEXT,
    etag TEXT,
    rev INTEGER NOT NULL DEFAULT 0,
    origin TEXT NOT NULL,
    mode TEXT NOT NULL,
    PRIMARY KEY (account_id, href)
  );
  CREATE INDEX caldav_links_event ON caldav_links(account_id, event_id);
  -- Sessions limited to one purpose, e.g. location reports of a phone.
  ALTER TABLE sessions ADD COLUMN scope TEXT;
  CREATE TABLE location_points (
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    at INTEGER NOT NULL,
    latitude REAL NOT NULL,
    longitude REAL NOT NULL,
    accuracy REAL,
    PRIMARY KEY (member_id, at)
  );
  CREATE TABLE location_state (
    member_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    paused INTEGER NOT NULL DEFAULT 0,
    paused_until INTEGER,
    paused_by TEXT,
    place_id TEXT,
    place_since INTEGER,
    last_fix INTEGER
  );
  ''',
  '''
  -- OAuth grant (JSON) of CalDAV accounts that need it, e.g. Google.
  ALTER TABLE caldav_accounts ADD COLUMN oauth TEXT;
  ''',
  '''
  -- Birthday of a member: "YYYY-MM-DD" or "--MM-DD" without the year.
  ALTER TABLE users ADD COLUMN birthday TEXT;
  ''',
  '''
  -- Who sees events from a CalDAV account besides its owner: JSON list of
  -- member ids, NULL for the whole family.
  ALTER TABLE caldav_accounts ADD COLUMN shared_with TEXT;
  UPDATE caldav_accounts SET shared_with = '[]' WHERE private_import = 1;
  -- Calendar profiles: connected calendars an admin switched off for a
  -- member (source = subscription id or "caldav:<account id>").
  CREATE TABLE calendar_hidden (
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    source TEXT NOT NULL,
    PRIMARY KEY (member_id, source)
  );
  ''',
  '''
  -- adult, child or guest (see MemberRole).
  ALTER TABLE users ADD COLUMN role TEXT NOT NULL DEFAULT 'adult';
  -- Push notifications via ntfy (or compatible), per member and device.
  CREATE TABLE push_targets (
    id TEXT PRIMARY KEY,
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    url TEXT NOT NULL,
    token TEXT,
    details INTEGER NOT NULL DEFAULT 0,
    created_at INTEGER NOT NULL,
    last_error TEXT
  );
  ''',
  '''
  -- Two-factor login with an authenticator app (TOTP, RFC 6238).
  ALTER TABLE users ADD COLUMN totp_secret TEXT;
  -- Secret shown during setup, active once a code was confirmed.
  ALTER TABLE users ADD COLUMN totp_pending TEXT;
  -- Last time step used: a code works only once.
  ALTER TABLE users ADD COLUMN totp_last_step INTEGER;
  CREATE TABLE recovery_codes (
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    code_hash TEXT NOT NULL,
    PRIMARY KEY (user_id, code_hash)
  );
  -- Accounts at a single sign-on provider (OpenID Connect) per member.
  CREATE TABLE sso_links (
    issuer TEXT NOT NULL,
    subject TEXT NOT NULL,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT,
    created_at INTEGER NOT NULL,
    PRIMARY KEY (issuer, subject)
  );
  -- How a session signed in: password, totp or sso (two-factor policy).
  ALTER TABLE sessions ADD COLUMN method TEXT;
  ''',
  '''
  -- What a service account (e.g. Home Assistant) may change.
  ALTER TABLE users ADD COLUMN service_access TEXT NOT NULL DEFAULT 'full';
  ''',
  '''
  -- Optional recurring local-time window for location sharing. Kept with the
  -- location state so it is never synchronised to unrelated family clients.
  ALTER TABLE location_state ADD COLUMN sharing_schedule TEXT;
  ''',
  '''
  -- Lists in other apps (Bring!, Microsoft To Do) kept in sync with tasks
  -- and shopping lists. Credentials are tokens, never passwords.
  CREATE TABLE list_accounts (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    provider TEXT NOT NULL,
    name TEXT NOT NULL,
    credentials TEXT NOT NULL,
    last_sync INTEGER,
    last_error TEXT,
    created_at INTEGER NOT NULL
  );
  -- Which Famio list ('tasks' or a shopping list id) goes with which list.
  CREATE TABLE list_links (
    account_id TEXT NOT NULL REFERENCES list_accounts(id) ON DELETE CASCADE,
    famio_list TEXT NOT NULL,
    remote_list TEXT NOT NULL,
    remote_name TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (account_id, famio_list)
  );
  -- Which entry there belongs to which Famio record, and the fingerprint of
  -- the state both sides last agreed on.
  CREATE TABLE list_items (
    account_id TEXT NOT NULL REFERENCES list_accounts(id) ON DELETE CASCADE,
    famio_list TEXT NOT NULL,
    item_id TEXT NOT NULL,
    remote_id TEXT NOT NULL,
    hash TEXT NOT NULL,
    PRIMARY KEY (account_id, famio_list, item_id)
  );
  ''',
  '''
  -- When a member's notifications arrive silently (QuietHours as JSON).
  CREATE TABLE quiet_hours (
    member_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    config TEXT NOT NULL
  );
  ''',
  '''
  -- Invitations: a one-time code (only its hash) for a new member.
  CREATE TABLE invites (
    id TEXT PRIMARY KEY,
    code_hash TEXT NOT NULL UNIQUE,
    role TEXT NOT NULL,
    display_name TEXT NOT NULL DEFAULT '',
    created_by TEXT,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    used_at INTEGER,
    used_by TEXT
  );
  ''',
  '''
  -- The revision the records had at a server time: tells which deletion
  -- marks are old enough to clean up.
  CREATE TABLE rev_marks (
    at INTEGER PRIMARY KEY,
    rev INTEGER NOT NULL
  );
  ''',
  '''
  -- The language of a member's app (de, en, es) for push messages.
  ALTER TABLE users ADD COLUMN language TEXT;
  ''',
  '''
  -- Steps of task checklists calendar apps saw as subtasks, and when they
  -- disappeared (see DavStepMarks).
  CREATE TABLE dav_steps (
    task_id TEXT NOT NULL,
    step_id TEXT NOT NULL,
    removed_rev INTEGER,
    PRIMARY KEY (task_id, step_id)
  );
  CREATE INDEX dav_steps_removed ON dav_steps (removed_rev);
  ''',
  '''
  -- Version and platform of the app a session uses (x-famio-app): the
  -- administration shows which devices still need an update.
  ALTER TABLE sessions ADD COLUMN app_version TEXT;
  ''',
  '''
  -- Browsers that get notices while the web app is closed (Web Push):
  -- the address at the browser's push service and its keys (RFC 8291).
  CREATE TABLE web_push_subscriptions (
    id TEXT PRIMARY KEY,
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    endpoint TEXT NOT NULL UNIQUE,
    p256dh TEXT NOT NULL,
    auth TEXT NOT NULL,
    device TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    last_error TEXT
  );
  CREATE INDEX web_push_member ON web_push_subscriptions (member_id);
  ''',
  '''
  -- Passkeys (WebAuthn): the public key of a member's device, bound to the
  -- host it was made for (rp_id); id is the credential id (base64url).
  CREATE TABLE passkeys (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    rp_id TEXT NOT NULL,
    public_key BLOB NOT NULL,
    sign_count INTEGER NOT NULL DEFAULT 0,
    name TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    last_used INTEGER
  );
  CREATE INDEX passkeys_user ON passkeys (user_id);
  ''',
  '''
  -- Properties calendar apps set on a Famio calendar (colour, order,
  -- name), per member (see DavProperties).
  CREATE TABLE dav_props (
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    calendar TEXT NOT NULL,
    ns TEXT NOT NULL,
    name TEXT NOT NULL,
    value TEXT NOT NULL,
    PRIMARY KEY (member_id, calendar, ns, name)
  );
  ''',
  '''
  -- iPhone apps installed from a Mac stop opening when their provisioning
  -- profile ends (x-famio-profile); the admins are told ahead of time,
  -- once per device and end (profile_noticed holds the end told about).
  ALTER TABLE sessions ADD COLUMN profile_expires INTEGER;
  ALTER TABLE sessions ADD COLUMN profile_noticed INTEGER;
  ''',
  '''
  CREATE TABLE trash (
    id TEXT PRIMARY KEY,
    collection TEXT NOT NULL,
    record_id TEXT NOT NULL,
    snapshot TEXT NOT NULL,
    deleted_rev INTEGER NOT NULL UNIQUE,
    deleted_at INTEGER NOT NULL,
    deleted_by TEXT,
    expires_at INTEGER NOT NULL
  );
  CREATE INDEX trash_expiry ON trash(expires_at);
  CREATE INDEX trash_target ON trash(collection, record_id);
  CREATE TABLE assignment_reminders (
    id TEXT PRIMARY KEY,
    sent_at INTEGER NOT NULL
  );
  ''',
  r'''
  CREATE INDEX records_collection_rev ON records(collection, rev);
  CREATE INDEX assignment_reminders_age ON assignment_reminders(sent_at);
  CREATE INDEX assignment_response_target ON records(
    json_extract(data, '$.targetCollection'), json_extract(data, '$.targetId')
  ) WHERE collection = 'assignment_responses' AND deleted = 0;
  ''',
  '''
  -- When sharing was paused: positions a phone measured then and sends
  -- later are dropped as well.
  ALTER TABLE location_state ADD COLUMN paused_at INTEGER;
  CREATE TABLE location_pauses (
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    start INTEGER NOT NULL,
    until INTEGER NOT NULL
  );
  CREATE INDEX location_pauses_member ON location_pauses(member_id, until);
  ''',
  '''
  -- Sharing schedules that applied until a change (null: none): positions
  -- a phone measured then and sends later are judged by them as well.
  CREATE TABLE location_schedules (
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    until INTEGER NOT NULL,
    schedule TEXT
  );
  CREATE INDEX location_schedules_member
    ON location_schedules(member_id, until);
  ''',
  '''
  -- Sessions of removed accounts: their devices learn why they were signed
  -- out and keep nothing of the account (#560). Only the token's hash.
  CREATE TABLE ended_sessions (
    token_hash TEXT PRIMARY KEY,
    reason TEXT NOT NULL,
    at INTEGER NOT NULL
  );
  ''',
  '''
  -- Devices that share a member's location (#576): the one switched on
  -- last leads, the others are only counted. The key is the session id
  -- (a prefix of the token's hash), never the token.
  CREATE TABLE location_devices (
    member_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    device_key TEXT NOT NULL,
    name TEXT,
    enabled_at INTEGER NOT NULL,
    last_report INTEGER NOT NULL,
    sent_fixes INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (member_id, device_key)
  );
  ''',
  '''
  -- The revision at which a tick of a task last changed: whether it is
  -- done, its due date and reminder, each step of its checklist. Tells
  -- what an older write of a guest or wall display changed itself (#558).
  CREATE TABLE task_marks (
    task_id TEXT NOT NULL,
    field TEXT NOT NULL,
    rev INTEGER NOT NULL,
    PRIMARY KEY (task_id, field)
  );
  ''',
  '''
  -- The member's place is not known: the phone that measured it signed
  -- out. The next precise position of another phone tells it without
  -- arrival or departure notices (#594).
  ALTER TABLE location_state ADD COLUMN place_unknown INTEGER NOT NULL
    DEFAULT 0;
  ''',
  '''
  -- Where a record's content last came from, for conflicts (#493): the
  -- revision a member last changed it at, and the session of that device.
  -- Rewrites by the server (audiences, substitutes, file references) keep
  -- both. Empty in older rows: there the revision counts, as before.
  ALTER TABLE records ADD COLUMN content_rev INTEGER;
  ALTER TABLE records ADD COLUMN session TEXT;
  ''',
  '''
  -- The app session that set up a phone's location-only token, or claimed
  -- it later on the same phone: a new password keeps only the location
  -- token of the device it is changed on (#610). The hash of that session's
  -- token, as in token_hash; empty for older tokens.
  ALTER TABLE sessions ADD COLUMN origin TEXT;
  ''',
  '''
  -- How the family calls a member („Oma“), shown with the name (#623).
  ALTER TABLE users ADD COLUMN relation TEXT;
  ''',
  '''
  -- Reads that went through all rows each time (#603): a sync page of a
  -- member reads their revocations in the order of revisions, every write
  -- of a record drops its revocations, and the daily clean-up removes old
  -- revocations and positions.
  CREATE INDEX IF NOT EXISTS revocations_member_rev
    ON revocations(member_id, rev);
  CREATE INDEX IF NOT EXISTS revocations_record ON revocations(collection, id);
  CREATE INDEX IF NOT EXISTS revocations_rev ON revocations(rev);
  CREATE INDEX IF NOT EXISTS location_points_at ON location_points(at);
  -- The same as the index of the UNIQUE constraint on rev.
  DROP INDEX IF EXISTS records_rev;
  ''',
  '''
  -- Which kinds of notifications a member switched off (#344), as
  -- NoticeChoices JSON. Without a row all arrive.
  CREATE TABLE notice_choices (
    member_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    config TEXT NOT NULL
  );
  ''',
  '''
  -- E-mails of the family's mailbox the server looked at (e-mail inbox):
  -- the mailbox (a hash of server, user and folder), the folder's
  -- UIDVALIDITY and the mail's UID, so none is filed twice; a hash of its
  -- Message-ID, sender, date and subject for when the server renumbers
  -- the folder; what became of it (imported, unknown sender, unverified,
  -- duplicate, failed, recheck, retry, gone) and how often its fetch was
  -- tried.
  CREATE TABLE mail_seen (
    mailbox TEXT NOT NULL,
    validity INTEGER NOT NULL,
    uid INTEGER NOT NULL,
    message_id TEXT,
    outcome TEXT NOT NULL,
    at INTEGER NOT NULL,
    attempts INTEGER NOT NULL DEFAULT 0,
    PRIMARY KEY (mailbox, validity, uid)
  );
  CREATE INDEX mail_seen_message ON mail_seen(mailbox, message_id);
  ''',
  '''
  -- "Nicht angekommen" (#628): the expected arrivals the adults were told
  -- were missing, per watch and family day (yyyy-MM-dd), so a restart does
  -- not tell them again; arrived_at once the arrival after it was told
  -- too. Nothing else is kept; rows go after two days.
  CREATE TABLE arrival_notices (
    watch_id TEXT NOT NULL,
    day TEXT NOT NULL,
    sent_at INTEGER NOT NULL,
    arrived_at INTEGER,
    PRIMARY KEY (watch_id, day)
  );
  ''',
  '''
  -- Care access for a period (#316): what a babysitter or grandparent sees
  -- (CareScope JSON) until ends_at, when the account is removed. An
  -- invitation may carry the scope (and a relation) for whoever redeems it.
  ALTER TABLE invites ADD COLUMN care TEXT;
  ALTER TABLE invites ADD COLUMN relation TEXT;
  CREATE TABLE care_access (
    member_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    scope TEXT NOT NULL,
    ends_at INTEGER NOT NULL,
    created_by TEXT,
    created_at INTEGER NOT NULL
  );
  ''',
  '''
  -- Days judged without a notice (arrived, a day off, sharing off): the
  -- updated_at of the watch they were judged for, so the day is judged
  -- once and again only after the watch changed (#628). Null for days the
  -- adults were told about.
  ALTER TABLE arrival_notices ADD COLUMN quiet_for INTEGER;
  ''',
  // Care accesses that ended (#316): their ids stay carers – a request
  // still on the way when the access ended gets nothing. No reference to
  // users: the account is gone by then.
  '''
  CREATE TABLE care_ended (
    member_id TEXT PRIMARY KEY,
    ended_at INTEGER NOT NULL
  );
  ''',
  '''
  -- Hashes of deleted calendar app passwords: the apps go on asking with
  -- them, which is no guessing (#719). Removed after 180 days.
  CREATE TABLE ended_app_passwords (
    secret_hash TEXT PRIMARY KEY,
    at INTEGER NOT NULL
  );
  ''',
];

/// Opens (and migrates) the SQLite database at [path]; `:memory:` for tests.
/// With [hexKey] the database is encrypted (see [openEncrypted]).
/// The `user_version` of a database this server has brought up to date; a
/// higher one was written by a newer Famio.
int get databaseVersion => _migrations.length;

/// Undoes the transaction of [db]. With a full disk SQLite did so itself;
/// asking again fails, and hid what had gone wrong (#720).
void rollBack(Database db) {
  if (!db.autocommit) db.execute('ROLLBACK');
}

Database openFamioDatabase(String path, {String? hexKey}) {
  final db = openEncrypted(path, hexKey: hexKey);
  db.execute('PRAGMA journal_mode = WAL;');
  // Safe with WAL (a crash never corrupts the file) and far fewer fsyncs.
  db.execute('PRAGMA synchronous = NORMAL;');
  db.execute('PRAGMA foreign_keys = ON;');
  final version = db.select('PRAGMA user_version').first.columnAt(0) as int;
  for (var i = version; i < _migrations.length; i++) {
    db.execute('BEGIN');
    try {
      db.execute(_migrations[i]);
      db.execute('PRAGMA user_version = ${i + 1}');
      db.execute('COMMIT');
    } catch (_) {
      rollBack(db);
      rethrow;
    }
  }
  return db;
}
