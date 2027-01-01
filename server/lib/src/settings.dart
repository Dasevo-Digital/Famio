import 'dart:convert';

import 'package:famio_shared/famio_shared.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:timezone/timezone.dart' as tz;

import 'api_exception.dart';
import 'database.dart';
import 'i18n.dart';

/// Settings admins can change at runtime from any connected app.
///
/// Values stored here win over [defaults] (environment variables, add-on
/// options); clearing a value falls back to the default again.
class SettingsStore {
  SettingsStore(this._db, {required this.defaults}) {
    _load();
  }

  final Database _db;
  final ServerSettings defaults;
  var _stored = const ServerSettings();
  late tz.Location _location;

  static const maxUploadLimitMb = 4096;

  /// Only the values set in the app.
  ServerSettings get stored => _stored;

  ServerSettings get effective => ServerSettings(
    publicUrl: _stored.publicUrl ?? defaults.publicUrl,
    timeZone: _location.name,
    maxUploadMb: _stored.maxUploadMb ?? defaults.maxUploadMb ?? 100,
    mapTileUrl: _stored.mapTileUrl ?? defaults.mapTileUrl,
    mapProvider:
        _stored.mapProvider ??
        defaults.mapProvider ??
        ((_stored.mapTileUrl ?? defaults.mapTileUrl) == null
            ? MapTileProvider.openStreetMap
            : MapTileProvider.custom),
    locationHistoryDays:
        _stored.locationHistoryDays ?? defaults.locationHistoryDays ?? 7,
    twoFactorRequired: _stored.twoFactorRequired,
    hiddenModules: _stored.hiddenModules,
    holidayRegion: _stored.holidayRegion,
    country: _stored.country,
  );

  /// The family's country; Germany unless an admin chose another.
  FamilyCountry get country =>
      FamilyCountry.parse(_stored.country) ?? FamilyCountry.de;

  tz.Location get location => _location;
  String? get publicUrl => effective.publicUrl;
  int get maxUploadBytes => effective.maxUploadMb! * 1024 * 1024;

  /// Applies [changes]; keys that are present but null reset to the default.
  /// Unknown keys and invalid values are rejected before anything is saved.
  void update(Map<String, Object?> changes) {
    final unknown = changes.keys.where((k) => !ServerSettings.keys.contains(k));
    if (unknown.isNotEmpty) {
      throw ApiException.badRequest(
        'unknown_setting',
        t('Unbekannte Einstellung: {names}', {'names': unknown.join(', ')}),
      );
    }
    final values = <String, Object?>{};
    for (final MapEntry(:key, :value) in changes.entries) {
      values[key] = switch (key) {
        'publicUrl' => _publicUrl(value),
        'timeZone' => _timeZone(value),
        'maxUploadMb' => _maxUpload(value),
        'mapTileUrl' => _mapTileUrl(value),
        'mapProvider' => _mapProvider(value),
        'locationHistoryDays' => _locationHistoryDays(value),
        'twoFactorRequired' => _policy(value),
        'hiddenModules' => _modules(value),
        'holidayRegion' => _region(value),
        'country' => _country(value),
        _ => null,
      };
    }
    // A federal state or canton always belongs to the family's country.
    // Changing only the country drops a region of the old one; an older
    // app that sends a German state for an Austrian family is refused.
    final country =
        FamilyCountry.parse(
          values.containsKey('country') ? values['country'] : _stored.country,
        ) ??
        FamilyCountry.de;
    final region = parseHolidayRegion(
      values.containsKey('holidayRegion')
          ? values['holidayRegion']
          : _stored.holidayRegion,
    );
    if (region != null && region.country != country) {
      if (values.containsKey('holidayRegion')) {
        throw ApiException.badRequest(
          'region_country_mismatch',
          t('Das Bundesland bzw. der Kanton gehört nicht zum gewählten Land'),
        );
      }
      values['holidayRegion'] = null;
    }
    final selectedProvider = values.containsKey('mapProvider')
        ? values['mapProvider'] as MapTileProvider?
        : effective.mapProvider;
    if (selectedProvider == MapTileProvider.openStreetMap &&
        values.containsKey('mapProvider')) {
      // The selection, not a stale URL, decides which provider every app
      // actually uses. This also removes a previous Martin/custom address.
      values['mapTileUrl'] = null;
    }
    if (selectedProvider != null &&
        selectedProvider != MapTileProvider.openStreetMap) {
      final tileUrl = values.containsKey('mapTileUrl')
          ? values['mapTileUrl'] as String?
          : effective.mapTileUrl;
      if (tileUrl == null) {
        throw ApiException.badRequest(
          'map_url_required',
          t(
            'Für Martin oder eine eigene Karte ist eine HTTPS-Kacheladresse nötig',
          ),
        );
      }
    }
    _db.execute('BEGIN');
    try {
      for (final MapEntry(:key, :value) in values.entries) {
        if (value == null) {
          _db.execute('DELETE FROM settings WHERE key = ?', [key]);
        } else {
          final stored = value is MapTileProvider ? value.wire : value;
          _db.execute(
            'INSERT INTO settings (key, value) VALUES (?, ?)'
            ' ON CONFLICT(key) DO UPDATE SET value = excluded.value',
            [key, jsonEncode(stored)],
          );
        }
      }
      _db.execute('COMMIT');
    } catch (_) {
      rollBack(_db);
      rethrow;
    }
    _load();
  }

  static const _ignoredStepsKey = 'setup.ignored';

  /// Setup steps admins chose to leave as they are (ids of SetupStep).
  Set<String> get ignoredSetupSteps {
    final row = _db.select('SELECT value FROM settings WHERE key = ?', [
      _ignoredStepsKey,
    ]).firstOrNull;
    return {
      for (final id
          in row == null
              ? const []
              : jsonDecode(row['value'] as String) as List)
        '$id',
    };
  }

  void ignoreSetupStep(String id, {required bool ignored}) {
    final ids = ignoredSetupSteps;
    ignored ? ids.add(id) : ids.remove(id);
    _db.execute(
      'INSERT INTO settings (key, value) VALUES (?, ?)'
      ' ON CONFLICT(key) DO UPDATE SET value = excluded.value',
      [_ignoredStepsKey, jsonEncode(ids.toList()..sort())],
    );
  }

  /// Removes every value set in the app, so the defaults apply again.
  void reset() => update({for (final key in ServerSettings.keys) key: null});

  void _load() {
    final json = {
      for (final row in _db.select('SELECT key, value FROM settings'))
        row['key'] as String: jsonDecode(row['value'] as String),
    };
    _stored = ServerSettings.fromJson(json);
    _location =
        _zone(_stored.timeZone) ??
        _zone(defaults.timeZone) ??
        tz.getLocation('Europe/Berlin');
  }

  static tz.Location? _zone(String? name) {
    if (name == null) return null;
    try {
      return tz.getLocation(name);
    } on tz.LocationNotFoundException {
      return null;
    }
  }

  static String? _publicUrl(Object? value) {
    final text = (value as String?)?.trim() ?? '';
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null || !uri.isScheme('https') || uri.host.isEmpty) {
      throw ApiException.badRequest(
        'invalid_public_url',
        t(
          'Öffentliche Adresse muss mit https:// beginnen, z. B. https://famio.example.org',
        ),
      );
    }
    return text.endsWith('/') ? text : '$text/';
  }

  static String? _timeZone(Object? value) {
    final text = (value as String?)?.trim() ?? '';
    if (text.isEmpty) return null;
    if (_zone(text) == null) {
      throw ApiException.badRequest(
        'invalid_time_zone',
        t('Unbekannte Zeitzone „{text}“ (Beispiel: Europe/Berlin)', {
          'text': text,
        }),
      );
    }
    return text;
  }

  static String? _mapTileUrl(Object? value) {
    final text = (value as String?)?.trim() ?? '';
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text.replaceAll(RegExp(r'[{}]'), ''));
    if (uri == null ||
        !uri.isScheme('https') ||
        !['{z}', '{x}', '{y}'].every(text.contains)) {
      throw ApiException.badRequest(
        'invalid_map_tiles',
        'Kartenkacheln: https-Adresse mit {z}, {x} und {y}, z. B. '
            'https://tiles.example.org/{z}/{x}/{y}.png',
      );
    }
    return text;
  }

  static MapTileProvider? _mapProvider(Object? value) {
    if (value == null || value == '') return null;
    final provider = MapTileProvider.parse(value);
    if (provider == null) {
      throw ApiException.badRequest(
        'invalid_map_provider',
        t('Kartenanbieter: osm, martin oder custom'),
      );
    }
    return provider;
  }

  static List<String>? _modules(Object? value) {
    if (value == null) return null;
    final list = value is List ? value : null;
    if (list == null ||
        list.any((m) => !ServerSettings.optionalModules.contains(m))) {
      throw ApiException.badRequest(
        'invalid_modules',
        t('Ausblendbar sind: {names}', {
          'names': ServerSettings.optionalModules.join(', '),
        }),
      );
    }
    final modules = {for (final m in list) m as String}.toList();
    return modules.isEmpty ? null : modules;
  }

  static String? _region(Object? value) {
    if (value == null || value == '') return null;
    if (parseHolidayRegion(value) == null) {
      throw ApiException.badRequest(
        'invalid_region',
        t('Bundesland oder Kanton als Kürzel, z. B. NW, AT-9 oder CH-ZH'),
      );
    }
    return value as String;
  }

  static String? _country(Object? value) {
    if (value == null || value == '') return null;
    final country = FamilyCountry.parse(value);
    if (country == null) {
      throw ApiException.badRequest(
        'invalid_country',
        t('Land als Kürzel: DE, AT oder CH'),
      );
    }
    // Germany is the default; it is stored as no value.
    return country == FamilyCountry.de ? null : country.code;
  }

  static String? _policy(Object? value) {
    if (value == null || value == '' || value == 'off') return null;
    final policy = TwoFactorPolicy.parse(value);
    if (policy == null) {
      throw ApiException.badRequest(
        'invalid_policy',
        t('Zwei-Faktor-Pflicht: off, admins, adults oder all'),
      );
    }
    return policy.name;
  }

  static int? _maxUpload(Object? value) {
    if (value == null) return null;
    final mb = value is int ? value : int.tryParse('$value');
    if (mb == null || mb < 1 || mb > maxUploadLimitMb) {
      throw ApiException.badRequest(
        'invalid_upload_limit',
        t('Upload-Grenze: 1 bis {max} MB', {'max': maxUploadLimitMb}),
      );
    }
    return mb;
  }

  static int? _locationHistoryDays(Object? value) {
    if (value == null) return null;
    final days = value is int ? value : int.tryParse('$value');
    if (days == null || days < 1 || days > 365) {
      throw ApiException.badRequest(
        'invalid_location_history',
        'Standortverlauf: 1 bis 365 Tage',
      );
    }
    return days;
  }
}
