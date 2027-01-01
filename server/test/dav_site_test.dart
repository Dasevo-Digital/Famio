import 'package:famio_server/src/dav/dav_client.dart';
import 'package:famio_server/src/dav/site.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

/// The login for a calendar stays with its provider (#732).
void main() {
  test('hosts of one provider', () {
    bool same(String a, String b) =>
        sameSite(Uri.parse('https://$a/'), Uri.parse('https://$b/'));
    for (final (a, b) in [
      ('caldav.icloud.com', 'p42-caldav.icloud.com'),
      ('beispiel.example', 'cloud.beispiel.example'),
      ('Cloud.Beispiel.example', 'dav.beispiel.example.'),
      ('cal.beispiel.co.uk', 'www.beispiel.co.uk'),
      ('cal.meier.duckdns.org', 'meier.duckdns.org'),
      ('nas', 'nas'),
      ('192.168.1.5', '192.168.1.5'),
    ]) {
      expect(same(a, b), isTrue, reason: '$a $b');
      expect(same(b, a), isTrue, reason: '$b $a');
    }
    for (final (a, b) in [
      ('beispiel.example', 'andere.example'),
      ('beispiel.co.uk', 'andere.co.uk'),
      ('meier.duckdns.org', 'mueller.duckdns.org'),
      ('meier.duckdns.org', 'duckdns.org'),
      ('icloud.com', 'icloud.com.andere.example'),
      ('192.168.1.5', '192.168.1.6'),
      ('nas', 'router'),
    ]) {
      expect(same(a, b), isFalse, reason: '$a $b');
      expect(same(b, a), isFalse, reason: '$b $a');
    }
  });

  /// Where the login went when [host] refers to [location].
  Future<(List<String>, Object?)> follow(String location) async {
    final asked = <String>[];
    final dav = DavClient(
      MockClient((request) async {
        expect(request.headers, contains('authorization'));
        asked.add('${request.url.scheme}://${request.url.authority}');
        return asked.length == 1
            ? http.Response('', 301, headers: {'location': location})
            : http.Response('<d:multistatus xmlns:d="DAV:"/>', 207);
      }),
      username: 'mama',
      password: 'geheim',
    );
    try {
      await dav.propfind(
        Uri.parse('https://cal.beispiel.example/dav/'),
        '<d:displayname/>',
      );
      return (asked, null);
    } on DavException catch (e) {
      return (asked, e);
    }
  }

  test('a redirect within it is followed', () async {
    for (final (location, to) in [
      ('/dav/2/', 'https://cal.beispiel.example'),
      ('https://p42.beispiel.example/', 'https://p42.beispiel.example'),
      // Without HTTPS only a server that does not know of its proxy.
      ('http://cal.beispiel.example/dav/2/', 'https://cal.beispiel.example'),
    ]) {
      final (asked, error) = await follow(location);
      expect(error, isNull, reason: location);
      expect(asked.last, to);
    }
  });

  test('one to somebody else is not, and says where', () async {
    for (final location in [
      'https://andere.example/dav/',
      'http://p42.beispiel.example/',
    ]) {
      final (asked, error) = await follow(location);
      expect(asked, ['https://cal.beispiel.example'], reason: location);
      expect('$error', contains(Uri.parse(location).host));
    }
  });

  test('nor calendars an answer places elsewhere', () async {
    String entry(String href, String props) =>
        '<d:response><d:href>$href</d:href><d:propstat><d:prop>$props</d:prop>'
        '<d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>';
    String status(String entries) =>
        '<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">'
        '$entries</d:multistatus>';
    Future<(List<String>, Object)> discover(String home) async {
      final asked = <String>[];
      final dav = DavClient(
        MockClient((request) async {
          asked.add(request.url.host);
          return http.Response(
            asked.length == 1
                ? status(
                    entry(
                      '/',
                      '<c:calendar-home-set><d:href>$home</d:href>'
                          '</c:calendar-home-set>',
                    ),
                  )
                : status(
                    [
                      for (final host in ['', 'https://andere.example'])
                        entry(
                          '$host/cal/',
                          '<d:resourcetype><d:collection/><c:calendar/>'
                              '</d:resourcetype><d:displayname>$host</d:displayname>',
                        ),
                    ].join(),
                  ),
            207,
          );
        }),
        username: 'mama',
        password: 'geheim',
      );
      try {
        final found = await dav.discover(
          Uri.parse('https://cal.beispiel.example/'),
        );
        return (asked, [for (final c in found) c.url]);
      } on DavException catch (e) {
        return (asked, e);
      }
    }

    final (asked, found) = await discover('https://p42.beispiel.example/home/');
    expect(asked, ['cal.beispiel.example', 'p42.beispiel.example']);
    expect(found, ['https://p42.beispiel.example/cal/']);
    final (elsewhere, error) = await discover('https://andere.example/home/');
    expect(elsewhere, ['cal.beispiel.example']);
    expect(error, isA<DavException>());
  });
}
