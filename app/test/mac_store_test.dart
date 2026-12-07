// The build for the Mac App Store (#633): like on iPhone and iPad it comes
// from the App Store, names no other platform and keeps its own keychain
// entry next to the Famio from the release page.
import 'dart:convert';

import 'package:famio/src/environment.dart';
import 'package:famio/src/widgets/update_check.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';

void main() {
  tearDown(() {
    AppEnv.debugStoreBuild = null;
    debugDefaultTargetPlatformOverride = null;
  });

  test('which build follows Apple\'s rules', () {
    for (final (platform, store, review, fromStore, entry) in [
      (TargetPlatform.macOS, true, true, true, 'famio-appstore'),
      (TargetPlatform.macOS, false, false, false, 'famio'),
      (TargetPlatform.iOS, true, true, true, 'famio'),
      (TargetPlatform.iOS, false, true, false, 'famio'),
      (TargetPlatform.android, true, false, false, 'famio'),
      (TargetPlatform.windows, false, false, false, 'famio'),
    ]) {
      debugDefaultTargetPlatformOverride = platform;
      AppEnv.debugStoreBuild = store;
      final what = '${platform.name}, store $store';
      expect(AppEnv.appleReview, review, reason: what);
      expect(AppEnv.fromAppStore, fromStore, reason: what);
      expect(AppEnv.vaultEntry, entry, reason: what);
    }
  });

  for (final store in [false, true]) {
    testWidgets(
      'the Mac ${store ? 'from the App Store' : 'from the release '
                'page'} ${store ? 'only compares the server' : 'compares itself'}',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        AppEnv.debugStoreBuild = store;
        PackageInfo.setMockInitialValues(
          appName: 'Famio',
          packageName: 'de.dasevo.famio',
          version: '2.0.50',
          buildNumber: '100',
          buildSignature: '',
        );
        final client = MockClient(
          (_) async => http.Response(
            jsonEncode({
              'tag_name': 'v2.0.61',
              'html_url':
                  'https://github.com/Dasevo-Digital/Famio/releases/tag/v2.0.61',
            }),
            200,
          ),
        );
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showUpdateCheck(
                  context,
                  serverVersion: '2.0.50',
                  client: client,
                ),
                child: const Text('start'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('start'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('Diese App: 2.0.50'),
          store ? findsNothing : findsOneWidget,
        );
        expect(
          find.text('Release ansehen'),
          store ? findsNothing : findsOneWidget,
        );
        debugDefaultTargetPlatformOverride = null;
      },
    );
  }
}
