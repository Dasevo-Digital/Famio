import 'package:famio_client/famio_client.dart';
import 'package:test/test.dart';

void main() {
  TransportSecurity of(String input) =>
      FamioApiClient.transportSecurity(FamioApiClient.normalizeUrl(input));

  test('https is encrypted', () {
    expect(of('https://famio.example.org'), TransportSecurity.encrypted);
  });

  test('plain http inside the home network is allowed', () {
    for (final host in [
      '192.168.1.164',
      '10.0.0.5:8765',
      '172.20.1.1',
      'localhost',
      'homeassistant.local:8765',
      'nas',
      '100.101.1.2', // Tailscale
      'http://[fd00::1]:8765',
      // Names a router hands out (#498).
      'fritz.box',
      'nas.fritz.box:8765',
      'famio.internal',
      'server.home',
      'nas.localdomain',
      'famio.home.arpa',
    ]) {
      expect(of(host), TransportSecurity.localNetwork, reason: host);
    }
  });

  // Names of the home network are no internet names: Famio is reached
  // there like at a home IP address, not with HTTPS on port 443 (#498).
  test('names of the home network are the home network', () {
    for (final host in [
      'fritz.box',
      'nas.fritz.box:8765',
      'famio.internal',
      'server.home',
      'pi.localdomain',
      'nas.lan',
      'famio.home.arpa',
    ]) {
      expect(of(host), TransportSecurity.localNetwork, reason: host);
    }
    // Real domains that merely look alike stay on the internet.
    for (final host in ['box.example.org', 'myhome.de', 'internal.example']) {
      expect(of(host), TransportSecurity.insecure, reason: host);
    }
  });

  test('plain http to the internet is insecure', () {
    for (final host in [
      'famio.example.org',
      'http://famio.example.org',
      '8.8.8.8',
      '172.32.0.1',
      // Public top-level domains that only look like home names.
      'famio.box',
      'example.homes',
      'famio.internals.example.org',
    ]) {
      expect(of(host), TransportSecurity.insecure, reason: host);
    }
  });
}
