import 'dart:io';

import 'package:test/test.dart';

/// What the installation files have to keep to (#732).
void main() {
  test('only root reads the settings the installer writes', () {
    for (final name in ['install.sh', 'proxmox-create.sh']) {
      final script = File('../deploy/lxc/$name').readAsStringSync();
      expect(
        RegExp(
          r'install -m (\d+) \S*famio\.env',
        ).allMatches(script.replaceAll('"', '')).map((m) => m[1]).toSet(),
        {'0600'},
        reason: name,
      );
    }
    // Also those of an older version, and copies next to them.
    expect(
      File('../deploy/lxc/install.sh').readAsStringSync(),
      contains('chmod go-rwx /etc/famio/famio.env*'),
    );
  });

  test('the images Famio is built on are fixed by their digest', () {
    List<String> images(String path) => [
      for (final m in RegExp(
        r'^FROM (\S+)(?: AS \S+)?$',
        multiLine: true,
      ).allMatches(File(path).readAsStringSync()))
        if (m[1] != 'scratch') m[1]!,
    ];
    final server = images('../Dockerfile');
    final addOn = images('../homeassistant-addon/famio/Dockerfile');
    expect(server, hasLength(2));
    expect(addOn, hasLength(2));
    for (final image in [...server, ...addOn]) {
      expect(image, matches(RegExp(r'@sha256:[0-9a-f]{64}$')));
    }
    // The add-on runs on the same as the standalone image.
    expect(addOn.last, server.last);
  });
}
