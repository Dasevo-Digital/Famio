import 'dart:io';

/// Whether [a] and [b] belong to the same provider, so that a password for
/// one may go to the other (#732): the same host, or hosts of one domain –
/// iCloud answers for `caldav.icloud.com` under `p42-caldav.icloud.com`.
bool sameSite(Uri a, Uri b) {
  final (one, other) = (_host(a), _host(b));
  if (one == other) return true;
  // Addresses and names of the home network have no domain in common.
  if (InternetAddress.tryParse(one) != null ||
      InternetAddress.tryParse(other) != null) {
    return false;
  }
  final site = _site(one);
  return site != null && site == _site(other);
}

String _host(Uri uri) =>
    uri.host.toLowerCase().replaceFirst(RegExp(r'\.$'), '');

/// The domain somebody registered: `icloud.com`, `famio.co.uk`,
/// `meier.duckdns.org`; null for a name that has none.
String? _site(String host) {
  final labels = host.split('.');
  final shared =
      labels.length >= 2 &&
      (_shared.contains(labels.skip(labels.length - 2).join('.')) ||
          labels.last.length == 2 &&
              _secondLevels.contains(labels[labels.length - 2]));
  final own = shared ? 3 : 2;
  return labels.length < own
      ? null
      : labels.skip(labels.length - own).join('.');
}

/// `co.uk`, `com.au` …
const _secondLevels = {
  'ac',
  'co',
  'com',
  'edu',
  'gov',
  'net',
  'ne',
  'or',
  'org',
};

/// Domains under which everybody gets a name of their own.
const _shared = {
  'azurewebsites.net',
  'changeip.com',
  'ddns.net',
  'ddnss.de',
  'dedyn.io',
  'dnshome.de',
  'duckdns.org',
  'dyndns.org',
  'dynv6.net',
  'feste-ip.net',
  'github.io',
  'goip.de',
  'herokuapp.com',
  'hopto.org',
  'ipv64.de',
  'ipv64.net',
  'mooo.com',
  'myds.me',
  'myfritz.net',
  'myqnapcloud.com',
  'ngrok.app',
  'ngrok.io',
  'no-ip.com',
  'no-ip.org',
  'nsupdate.info',
  'pages.dev',
  'selfhost.de',
  'selfhost.eu',
  'spdns.de',
  'spdns.org',
  'synology.me',
  'trycloudflare.com',
  'workers.dev',
  'zapto.org',
};
