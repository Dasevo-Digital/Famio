import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

/// Tracks connected WebSocket clients and nudges them when data changes.
///
/// Messages are only hints (`{"type":"rev","rev":n}`); clients then pull via
/// `/api/sync`, so a missed message costs latency, never data.
class ChangeHub {
  /// The connected clients and whose they are.
  final _clients = <WebSocketChannel, String>{};

  int get connectedClients => _clients.length;

  void add(
    WebSocketChannel channel, {
    required int rev,
    required String memberId,
  }) {
    _clients[channel] = memberId;
    channel.sink.add(jsonEncode({'type': 'rev', 'rev': rev}));
    channel.stream.listen(
      (_) {}, // Clients only send pings; nothing to do.
      onDone: () => _clients.remove(channel),
      onError: (_) => _clients.remove(channel),
      cancelOnError: true,
    );
  }

  /// Closes the connections of [memberId]: its account went (#316, #373).
  void closeFor(String memberId) {
    for (final MapEntry(key: client, value: id) in _clients.entries.toList()) {
      if (id != memberId) continue;
      _clients.remove(client);
      client.sink.close();
    }
  }

  void notifyRev(int rev) => _broadcast({'type': 'rev', 'rev': rev});

  void notifyMembersChanged() => _broadcast({'type': 'members'});

  /// A setting the apps only notice when they sync changed (the family's
  /// time zone, the upload limit, the two-factor policy): they sync now
  /// instead of at their next poll.
  void notifySettingsChanged() => _broadcast({'type': 'settings'});

  void _broadcast(Map<String, Object?> message) {
    final text = jsonEncode(message);
    for (final client in _clients.keys.toList()) {
      client.sink.add(text);
    }
  }

  Future<void> close() async {
    for (final client in _clients.keys.toList()) {
      await client.sink.close();
    }
    _clients.clear();
  }
}
