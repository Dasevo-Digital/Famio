import 'package:famio_shared/famio_shared.dart';

/// Messages of the client that the app shows. German; an app translates
/// them through [sharedTexts] (keys `Client|<German text>`).
abstract final class ClientTexts {
  static String _t(String german, [Map<String, Object?> args = const {}]) =>
      sharedText('Client|$german', german, args);

  static String get googleCanceled => _t('Anmeldung bei Google abgebrochen');

  static String googleFailed(Object? error) =>
      _t('Google-Anmeldung fehlgeschlagen ({error})', {'error': error});

  static String get googleNotCompleted =>
      _t('Die Google-Anmeldung wurde nicht abgeschlossen');

  static String get googleConnected => _t('Mit Google verbunden');

  static String get googleNotConnected => _t('Nicht verbunden');

  static String get googleCloseWindow =>
      _t('Du kannst dieses Fenster schließen und zu Famio zurückkehren.');

  static String get googleInApp => _t(
    'Google-Kalender bitte in der Famio-App am Computer oder Handy '
    'verbinden.',
  );

  static String get tlsRejected => _t(
    'Das Zertifikat des Servers passt nicht zum bestätigten. Wurde der '
    'Server neu eingerichtet? Dann die Adresse neu eingeben und den '
    'Fingerabdruck mit dem Server-Log vergleichen.',
  );

  static String get tlsFailed => _t('Verschlüsselte Verbindung fehlgeschlagen');

  static String get notFamio => _t('Das ist kein Famio-Server');
  static String get syncFailed =>
      _t('Der Abgleich ist unerwartet abgebrochen. Famio versucht es wieder.');
  static String get transferTooLarge =>
      _t('Die Datei überschreitet die Größenbegrenzung für diese Übertragung.');
  static String get transferCancelled => _t('Übertragung abgebrochen');

  /// The chosen file could not be read on this device (gone, no access,
  /// not downloaded from a cloud folder), not a network failure (#588).
  static String get fileUnreadable => _t(
    'Die Datei lässt sich nicht lesen. Ist sie noch vorhanden? Bitte noch '
    'einmal auswählen.',
  );
  static String get fileStorageFailed => _t(
    'Die Datei konnte nicht gespeichert oder geöffnet werden. Bitte Speicherplatz und Zugriffsrechte prüfen.',
  );

  /// No room for what was to be written on this device (#733).
  static String get deviceFull => _t(
    'Der Speicher auf diesem Gerät ist voll. Mach etwas Platz frei und '
    'versuche es dann noch einmal.',
  );

  /// Famio runs on this device without a server (#635): what needs one
  /// is not available.
  static String get localOnly => _t(
    'Das geht nur mit einem Famio-Server. Famio läuft auf diesem Gerät '
    'ohne Server.',
  );

  static String uploadFailed(Object? error) =>
      _t('Upload fehlgeschlagen ({error})', {'error': error});

  /// Why a connection failed, in words for the family (#498): the usual
  /// causes by name, anything else with the technical reason.
  static String unreachable(Object? error) {
    final text = '$error';
    String? cause;
    if (text.contains('Failed host lookup') ||
        text.contains('nodename nor servname') ||
        text.contains('No address associated')) {
      cause = _t(
        'Die Adresse wurde nicht gefunden. Ist sie richtig geschrieben?',
      );
    } else if (text.contains('Connection refused')) {
      cause = _t('Unter dieser Adresse antwortet kein Famio-Server.');
    } else if (text.contains('timed out') ||
        text.contains('TimeoutException') ||
        text.contains('Transfer deadline')) {
      cause = _t(
        'Der Server antwortet nicht. Ist das Gerät im richtigen Netz?',
      );
    } else if (text.contains('Network is unreachable') ||
        text.contains('No route to host') ||
        text.contains('not connected to the internet')) {
      cause = _t('Keine Netzverbindung zum Server.');
    }
    return cause == null
        ? _t('Server nicht erreichbar ({error})', {'error': error})
        : _t('Server nicht erreichbar: {cause}', {'cause': cause});
  }

  static String unexpectedAnswer(int status) =>
      _t('Unerwartete Antwort vom Server (HTTP {status})', {'status': status});

  static String error(int status) => _t('Fehler {status}', {'status': status});

  /// Reminders of a lift: the one who brings, the one who picks up.
  static String liftDropOff(String title) =>
      _t('🚗 Bringen: {title}', {'title': title});

  static String liftPickUp(String title) =>
      _t('🚗 Abholen: {title}', {'title': title});

  /// Every message once, for the translation check.
  static List<String> all() => [
    googleCanceled,
    googleFailed(''),
    googleNotCompleted,
    googleConnected,
    googleNotConnected,
    googleCloseWindow,
    googleInApp,
    tlsRejected,
    tlsFailed,
    notFamio,
    syncFailed,
    transferTooLarge,
    transferCancelled,
    fileUnreadable,
    fileStorageFailed,
    deviceFull,
    localOnly,
    uploadFailed(''),
    unreachable(''),
    unreachable('Failed host lookup'),
    unreachable('Connection refused'),
    unreachable('timed out'),
    unreachable('No route to host'),
    unexpectedAnswer(0),
    error(0),
    liftDropOff(''),
    liftPickUp(''),
  ];
}
