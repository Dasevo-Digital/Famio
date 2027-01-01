import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/web_link.dart';
import '../l10n.dart';

/// Opens [address], which someone typed into an entry, in the browser. What
/// is no web address is not handed to the system: a message says so (#589).
Future<void> openWebLink(BuildContext context, String address) async {
  final messenger = ScaffoldMessenger.of(context);
  final uri = webLink(address);
  var opened = false;
  if (uri != null) {
    try {
      opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } on PlatformException {
      // No browser, or the system refuses the address.
    }
  }
  if (opened) return;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        uri == null ? tr.subscriptionsLinkInvalid : tr.commonBrowserFailed,
      ),
    ),
  );
}
