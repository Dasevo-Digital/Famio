import 'package:famio_client/famio_client.dart';
import 'package:flutter/foundation.dart';

import '../l10n.dart';

/// iPhones and iPads ask once whether Famio may reach devices in the home
/// network ("Lokales Netzwerk"). Refused there (or later in the settings),
/// a connection to the Famio server at home fails as if there were no
/// route, and the message alone does not say why (#498). [error] of
/// connecting to [address] then also says where to allow it; anything
/// else stays as it is.
ApiError withLocalNetworkHint(
  ApiError error,
  String address, {
  TargetPlatform? platform,
}) {
  final ios =
      !kIsWeb && (platform ?? defaultTargetPlatform) == TargetPlatform.iOS;
  if (!ios || error.code != 'network') return error;
  final Uri uri;
  try {
    uri = FamioApiClient.normalizeUrl(address);
  } on FormatException {
    return error;
  }
  final host = uri.host.toLowerCase();
  // The device itself needs no permission.
  if (host == 'localhost' || host.startsWith('127.') || host == '::1') {
    return error;
  }
  if (FamioApiClient.transportSecurity(uri.replace(scheme: 'http')) !=
      TransportSecurity.localNetwork) {
    return error;
  }
  // A server that refused the connection was reached: access is allowed.
  if (error.message == ClientTexts.unreachable('Connection refused')) {
    return error;
  }
  return ApiError(
    error.status,
    error.code,
    '${error.message}\n${tr.connectLocalNetworkHint}',
  );
}
