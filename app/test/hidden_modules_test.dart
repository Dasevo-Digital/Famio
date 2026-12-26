import 'package:famio/src/design/palette.dart';
import 'package:famio/src/screens/home_shell.dart';
import 'package:famio_client/famio_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('switched-off areas leave the navigation', () {
    final all = sectionsFor(MemberRole.adult, school: true);
    expect(all, contains(FamioSection.budget));
    final some = sectionsFor(
      MemberRole.adult,
      hidden: {'budget', 'meals'},
      school: true,
    );
    expect(some, isNot(contains(FamioSection.budget)));
    expect(some, isNot(contains(FamioSection.meals)));
    expect(some, containsAll([FamioSection.home, FamioSection.settings]));
    expect(some.length, all.length - 2);
  });

  test('guests keep their own limits on top', () {
    final guest = sectionsFor(MemberRole.guest, hidden: {'chat'}, school: true);
    expect(guest, isNot(contains(FamioSection.chat)));
    expect(guest, isNot(contains(FamioSection.budget)));
    expect(guest, contains(FamioSection.shopping));
    expect(guest, isNot(contains(FamioSection.timetable)));
  });

  test('the timetable is there once a child needs it, if wanted', () {
    List<FamioSection> of({
      required bool school,
      Set<String> hidden = const {},
    }) => sectionsFor(MemberRole.adult, school: school, hidden: hidden);
    expect(of(school: false), isNot(contains(FamioSection.timetable)));
    expect(of(school: true), contains(FamioSection.timetable));
    expect(
      of(school: true, hidden: {'timetable'}),
      isNot(contains(FamioSection.timetable)),
    );
  });

  test('every area that can be hidden is a section of the app', () {
    for (final name in ServerSettings.optionalModules) {
      // The list connections and subscriptions are features and tiles a
      // part of the start page, not sections.
      if (name == ServerSettings.listSyncModule ||
          name == ServerSettings.subscriptionsModule ||
          ServerSettings.tileModules.contains(name)) {
        continue;
      }
      expect(FamioSection.values.map((s) => s.name), contains(name));
    }
  });
}
